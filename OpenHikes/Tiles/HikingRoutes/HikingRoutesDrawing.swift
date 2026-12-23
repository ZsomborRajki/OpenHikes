//
//  HikingRoutesDrawing.swift
//  OpenHikes
//
//  One tile of the hiking-routes layer, drawn: the lines of the squares it
//  overlaps, stroked as ``HikingRoutesStyle`` strokes its zoom, and every sign
//  that reaches into it. Apart from the renderer, so that a suite can draw a
//  tile into any bitmap.
//
//  A tile pixel is `1 / zoomScale` map points, the unit of the context MapKit
//  hands a renderer.
//
//  **Both edges of the map at the antimeridian.** MapKit names every tile on
//  the world's own copy, and a line across the antimeridian runs off one edge
//  of it (``DrawnRouteSquare``). So a tile draws each line and each sign where
//  it is and a world's width to either side, and needs the squares beyond the
//  edge its reach crosses. A tile named past the edge would be drawn just the
//  same.
//

import CoreGraphics
import CoreLocation
import Foundation
import MapKit

nonisolated enum HikingRoutesDrawing {
    /// How far apart, in tile pixels, two vertices have to be for both to be
    /// stroked.
    private static let minimumStep: CGFloat = 0.5
    /// How far beside a tile a sign that reaches into it can stand, in tile
    /// pixels: half ``WaymarkSign/maximumWidth``.
    static let signReach: CGFloat = 24

    /// The map zoom a tile at `zoomScale` is drawn for.
    static func zoom(for zoomScale: MKZoomScale) -> Int {
        SlippyTileMath.zoom(forScale: Double(zoomScale))
    }

    /// The squares a tile needs: every square of its zoom's level that the
    /// tile, and a line's width or a sign's reach around it, overlaps, across
    /// the antimeridian too.
    static func neededSquares(for mapRect: MKMapRect, zoomScale: MKZoomScale) -> [RouteSquare] {
        let zoom = zoom(for: zoomScale)
        guard let level = RouteSquareLevel.level(forZoom: zoom) else { return [] }
        let reach = Double(max(HikingRoutesStyle.widestStroke(atZoom: zoom), signReach) / zoomScale)
        let reached = mapRect.insetBy(dx: -reach, dy: -reach)
        // Cut at the poles only: east and west, the grid wraps round.
        let rect = reached.intersection(
            MKMapRect(x: reached.minX, y: 0, width: reached.width, height: MKMapSize.world.height)
        )
        guard !rect.isNull, !rect.isEmpty else { return [] }
        let box = RouteSquareBounds(
            south: MKMapPoint(x: 0, y: rect.maxY).coordinate.latitude,
            west: longitude(atX: rect.minX),
            north: MKMapPoint(x: 0, y: rect.minY).coordinate.latitude,
            east: longitude(atX: rect.maxX)
        )
        return RouteSquareGrid.squares(at: level, covering: box)
    }

    /// The longitude `x` map points across, counted on past ±180°.
    private static func longitude(atX x: Double) -> Double {
        let width = MKMapSize.world.width
        let turns = (x / width).rounded(.down)
        return MKMapPoint(x: x - turns * width, y: 0).coordinate.longitude + turns * 360
    }

    /// Draws the part of `squares` inside `mapRect` into `context`: `point`
    /// turns a map point into one of the renderer's.
    static func draw(
        _ squares: [DrawnRouteSquare],
        in mapRect: MKMapRect,
        zoomScale: MKZoomScale,
        context: CGContext,
        point: (MKMapPoint) -> CGPoint
    ) {
        let zoom = zoom(for: zoomScale)
        // Map points in a tile pixel.
        let pixel = 1 / zoomScale
        strokeLines(of: squares, in: mapRect, zoom: zoom, pixel: pixel, context: context, point: point)
        drawWaymarks(of: squares, in: mapRect, zoom: zoom, pixel: pixel, context: context, point: point)
    }
}

nonisolated private extension HikingRoutesDrawing {
    /// Strokes every line near the tile, one pass a stroke of the zoom's style.
    /// A stroke takes every path it draws at once, so where two lines cross, a
    /// translucent stroke is laid down once rather than twice.
    static func strokeLines(
        of squares: [DrawnRouteSquare],
        in mapRect: MKMapRect,
        zoom: Int,
        pixel: CGFloat,
        context: CGContext,
        point: (MKMapPoint) -> CGPoint
    ) {
        let reach = Double(HikingRoutesStyle.widestStroke(atZoom: zoom) * pixel)
        let near = mapRect.insetBy(dx: -reach, dy: -reach)
        let step = Double(minimumStep * pixel)
        var paths: [RouteNetworkSet: CGMutablePath] = [:]
        for square in squares {
            for line in square.lines {
                forEachWorldCopy(of: line.bounds, reaching: near) { shift in
                    let path = paths[line.networks] ?? CGMutablePath()
                    paths[line.networks] = path
                    add(line.points, to: path, skippingCloserThan: step) { vertex in
                        point(MKMapPoint(x: vertex.x + shift, y: vertex.y))
                    }
                }
            }
        }
        guard !paths.isEmpty else { return }

        context.saveGState()
        context.setLineJoin(.round)
        context.setLineCap(.round)
        for stroke in HikingRoutesStyle.strokes(atZoom: zoom) {
            let drawn = paths.filter { stroke.draws($0.key) }.values
            guard !drawn.isEmpty else { continue }
            for path in drawn {
                context.addPath(path)
            }
            // Always set, solid or not: MapKit can leave a dash on the context.
            context.setLineDash(phase: 0, lengths: stroke.dash.map { $0 * pixel })
            context.setLineWidth(stroke.width * pixel)
            context.setStrokeColor(stroke.color)
            context.strokePath()
        }
        context.restoreGState()
    }

    /// Draws each sign that reaches into the tile, from the list its square
    /// placed for this zoom, which every tile draws from.
    static func drawWaymarks(
        of squares: [DrawnRouteSquare],
        in mapRect: MKMapRect,
        zoom: Int,
        pixel: CGFloat,
        context: CGContext,
        point: (MKMapPoint) -> CGPoint
    ) {
        for square in squares {
            for mark in square.waymarks(atZoom: zoom) {
                let size = square.signSizes[mark.sign]
                let width = Double(size.width * pixel), height = Double(size.height * pixel)
                let frame = MKMapRect(
                    x: mark.center.x - width / 2,
                    y: mark.center.y - height / 2,
                    width: width,
                    height: height
                )
                forEachWorldCopy(of: frame, reaching: mapRect) { shift in
                    context.saveGState()
                    let center = point(MKMapPoint(x: mark.center.x + shift, y: mark.center.y))
                    context.translateBy(x: center.x, y: center.y)
                    context.scaleBy(x: pixel, y: pixel)
                    square.signs[mark.sign].draw(in: context, size: size)
                    context.restoreGState()
                }
            }
        }
    }

    /// Calls `body` with each shift `rect` is drawn at to reach `tile`: none,
    /// and a world's width west or east. Away from the map's edges each shifted
    /// copy is ruled out by one comparison, because testing a dense square in
    /// full at all three shifts takes several times as long.
    static func forEachWorldCopy(of rect: MKMapRect, reaching tile: MKMapRect, _ body: (Double) -> Void) {
        let width = MKMapSize.world.width
        if rect.intersects(tile) { body(0) }
        if rect.maxX - width > tile.minX, rect.offsetBy(dx: -width, dy: 0).intersects(tile) { body(-width) }
        if rect.minX + width < tile.maxX, rect.offsetBy(dx: width, dy: 0).intersects(tile) { body(width) }
    }

    /// `points` as a subpath, leaving out each vertex closer than `step` to the
    /// last one kept, on either axis, which is cheaper than a distance, and
    /// always keeping the last, so joined lines still meet. Zoomed out, most
    /// vertices are inside one pixel, and stroking them is the cost of a tile.
    static func add(
        _ points: [MKMapPoint],
        to path: CGMutablePath,
        skippingCloserThan step: Double,
        point: (MKMapPoint) -> CGPoint
    ) {
        guard let first = points.first, let last = points.last else { return }
        path.move(to: point(first))
        var kept = first
        for vertex in points.dropFirst().dropLast()
        where abs(vertex.x - kept.x) >= step || abs(vertex.y - kept.y) >= step {
            path.addLine(to: point(vertex))
            kept = vertex
        }
        path.addLine(to: point(last))
    }
}
