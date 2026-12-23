//
//  HikingRoutesRenderer.swift
//  OpenHikes
//
//  The hiking-routes layer on the map: one overlay the size of the world, and a
//  renderer that draws into each of MapKit's tiles what ``HikingRoutesDrawing``
//  makes of it.
//
//  **A tile waits for every square it overlaps.** ``canDraw(_:zoomScale:)``
//  answers no until they are all in memory and asks for the missing ones, which
//  redraw the tile when they arrive. Drawing with some of them would stop a
//  line at the edge of a square that has not come yet.
//
//  **A redraw is asked for on the main thread**, where `setNeedsDisplay`
//  belongs: the squares arrive on a thread of their own.
//

import CoreLocation
import MapKit

nonisolated final class HikingRoutesOverlay: NSObject, MKOverlay, Sendable {
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world
    /// On the overlay, so the renderer MapKit asks for is built with them.
    let squares: HikingRouteSquares

    init(squares: HikingRouteSquares) {
        self.squares = squares
    }
}

/// `@unchecked Sendable` because MapKit draws on threads of its own and the
/// superclass is not declared `Sendable`; the squares' state is behind their
/// own lock.
nonisolated final class HikingRoutesRenderer: MKOverlayRenderer, @unchecked Sendable {
    private let squares: HikingRouteSquares

    init(overlay: HikingRoutesOverlay) {
        squares = overlay.squares
        super.init(overlay: overlay)
    }

    override func canDraw(_ mapRect: MKMapRect, zoomScale: MKZoomScale) -> Bool {
        let needed = HikingRoutesDrawing.neededSquares(for: mapRect, zoomScale: zoomScale)
        guard !needed.isEmpty else { return false }
        if squares.holdsAll(needed) { return true }
        // The squares can come in between the two questions, and then nobody
        // would ask for a redraw, so the tile is drawn now.
        return !request(needed, for: mapRect, zoomScale: zoomScale) && squares.holdsAll(needed)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let needed = HikingRoutesDrawing.neededSquares(for: mapRect, zoomScale: zoomScale)
        guard !needed.isEmpty else { return }
        let drawn = squares.drawable(needed)
        guard !drawn.isEmpty else {
            // A square was let go between `canDraw` saying yes and this, and
            // MapKit would keep the empty tile as drawn.
            if !request(needed, for: mapRect, zoomScale: zoomScale) {
                redraw(mapRect, zoomScale: zoomScale)
            }
            return
        }
        HikingRoutesDrawing.draw(drawn, in: mapRect, zoomScale: zoomScale, context: context) { self.point(for: $0) }
    }

    @discardableResult private func request(
        _ needed: [RouteSquare],
        for mapRect: MKMapRect,
        zoomScale: MKZoomScale
    ) -> Bool {
        let tile = HikingRouteSquares.Tile(x: mapRect.minX, y: mapRect.minY, zoomScale: Double(zoomScale))
        return squares.request(needed, for: tile) { [weak self] in
            self?.redraw(mapRect, zoomScale: zoomScale)
        }
    }

    private func redraw(_ mapRect: MKMapRect, zoomScale: MKZoomScale) {
        Task { @MainActor [weak self] in self?.setNeedsDisplay(mapRect, zoomScale: zoomScale) }
    }
}
