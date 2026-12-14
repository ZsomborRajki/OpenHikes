//
//  WalkShareMap.swift
//  OpenHikes
//
//  The trail on a map, as a picture a share card can be drawn on: what a
//  hike with no photographs is shared over, and what the editor's strip
//  offers first.
//
//  Apple's satellite map with its labels, snapshotted to the card's own
//  shape, with the trail fitted into the part of the card the figures leave
//  free and drawn on it here. The snapshot carries Apple's mark in its
//  bottom-left corner, inside the band the card keeps for the wordmark,
//  which is why a map is never moved or zoomed (``WalkSharePicture/isMap``):
//  the mark has to stay on the picture.
//
//  With no map to be had (no signal, or a test launch, which asks for none)
//  the trail is drawn the same size on the hike's own color instead, so
//  *Map* always gives a card. See ``poster(_:)``.
//

import CoreLocation
import MapKit
import UIKit

/// The trail as coordinates: what a map is drawn from.
nonisolated struct WalkShareTrack: Sendable {
    /// One line per walked run of the trail; nothing across a pause.
    let lines: [[CLLocationCoordinate2D]]
    /// The stretches the walk covered.
    let walked: [[CLLocationCoordinate2D]]

    static let empty = Self(lines: [], walked: [])
}

nonisolated struct WalkShareMapRequest: Sendable {
    let track: WalkShareTrack
    /// The same trail fitted into a unit square, for ``WalkShareMap/poster(_:)``.
    let shape: WalkShareRouteShape
    let format: WalkShareFormat
    /// The hike's color, which the trail is drawn in.
    let tint: UIColor
}

/// The map for a request, or `nil` when none could be had.
///
/// A deliberate test seam (see *Deliberate test seams* in `AGENTS.md`): the
/// one implementation asks Apple's map servers, which no suite may reach.
typealias WalkShareMapRendering = @Sendable (WalkShareMapRequest) async -> PhotoImage?

nonisolated enum WalkShareMap {
    /// The width a map is drawn at, in points: the width the card's boxes
    /// were designed at (``WalkShareMetrics/referenceWidth``), so a label on
    /// the map is the size beside them that it is in Maps.
    static let pointWidth: CGFloat = 402
    /// The pixels per point a poster is drawn at, which makes it as wide as
    /// the exported picture or wider.
    static let posterScale: CGFloat = 3

    /// The part of the card the trail is fitted into, as shares of the card:
    /// clear of the figures and the wordmark along the bottom, and of the
    /// edges.
    static let trailTop: CGFloat = 0.1
    static let trailSide: CGFloat = 0.12
    static let trailBottom: CGFloat = 0.36
    /// The least ground a map shows across the trail's frame, so a walk
    /// round one field is not a picture of a hedge.
    static let minimumSpanMeters = 600.0

    private static let lineWidth: CGFloat = 4.5
    private static let casingWidth: CGFloat = 1.5
    private static let faintWidthShare: CGFloat = 0.7
    private static let faintOpacity: CGFloat = 0.55
    private static let dotRadiusShare: CGFloat = 1.25
    private static let dotRingShare: CGFloat = 1.5
    /// Points closer than this to the last one drawn are left out.
    private static let minimumStep: CGFloat = 0.75

    /// What this launch draws its maps with: Apple's, or nothing for a test
    /// launch, which gets the poster.
    @MainActor
    static func forThisLaunch() -> WalkShareMapRendering? {
        // A guard rather than a conditional: Swift 6.3, which CodeQL compiles
        // with, fails without a diagnostic on a closure beside a `nil`.
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return { request in await snapshot(request) }
    }

    static func pointSize(for format: WalkShareFormat) -> CGSize {
        CGSize(width: pointWidth, height: (pointWidth / format.aspect).rounded())
    }

    /// Where on a card of `size` the trail is fitted.
    static func trailFrame(on size: CGSize) -> CGRect {
        CGRect(
            x: size.width * trailSide,
            y: size.height * trailTop,
            width: size.width * (1 - 2 * trailSide),
            height: size.height * (1 - trailTop - trailBottom)
        )
    }

    /// The ground a card of `size` shows so that `box` fills
    /// ``trailFrame(on:)`` along its tighter side and is centered in it.
    ///
    /// Measured from the box's west edge by its eastward span, so a trail
    /// across the antimeridian is the few kilometers it covers.
    static func mapRect(around box: TileBoundingBox, on size: CGSize) -> MKMapRect {
        let world = MKMapSize.world.width
        let northWest = MKMapPoint(CLLocationCoordinate2D(latitude: box.northLat, longitude: box.westLon))
        let southWest = MKMapPoint(CLLocationCoordinate2D(latitude: box.southLat, longitude: box.westLon))
        let width = box.lonSpan / 360 * world
        let height = southWest.y - northWest.y
        let frame = trailFrame(on: size)
        let middleLatitude = (box.southLat + box.northLat) / 2
        let minimumSpan = minimumSpanMeters / MKMetersPerMapPointAtLatitude(middleLatitude)
        // Map points to one point of the card.
        let scale = max(
            width / frame.width,
            height / frame.height,
            minimumSpan / min(frame.width, frame.height)
        )
        return MKMapRect(
            x: northWest.x + width / 2 - frame.midX * scale,
            y: northWest.y + height / 2 - frame.midY * scale,
            width: size.width * scale,
            height: size.height * scale
        )
    }

    /// Apple's map under the trail, or `nil` when it could not be had.
    @concurrent
    static func snapshot(_ request: WalkShareMapRequest) async -> PhotoImage? {
        guard let box = TileBoundingBox(route: Array(request.track.lines.joined())) else { return nil }
        let size = pointSize(for: request.format)
        let options = MKMapSnapshotter.Options()
        options.mapRect = mapRect(around: box, on: size)
        options.size = size
        // Flat, so a point on the picture is the coordinate under it.
        let configuration = MKHybridMapConfiguration(elevationStyle: .flat)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }

        let image = snapshot.image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        func placed(_ lines: [[CLLocationCoordinate2D]]) -> [[CGPoint]] {
            lines.map { thinned($0.map { snapshot.point(for: $0) }) }.filter { $0.count > 1 }
        }
        let trail = placed(request.track.lines)
        let walked = placed(request.track.walked)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            image.draw(at: .zero)
            draw(
                trail: trail,
                walked: walked,
                line: request.tint,
                casing: .white,
                unit: image.size.width / pointWidth,
                in: context.cgContext
            )
        }
    }

    /// The trail on the hike's own color, at the size and place a map would
    /// have drawn it: what *Map* gives when there is no map to be had.
    ///
    /// Off the main actor, as the map is: it is a bitmap the export's width,
    /// a few tens of milliseconds to draw.
    @concurrent
    static func poster(_ request: WalkShareMapRequest) async -> PhotoImage {
        assertOffMainThread("A share card's map poster must be drawn off the main thread")
        let size = pointSize(for: request.format)
        let frame = trailFrame(on: size)
        // The unit square the trail was fitted into, as large as the frame
        // takes and centered in it.
        let side = min(frame.width, frame.height)
        let square = CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side)
        func placed(_ lines: [[CGPoint]]) -> [[CGPoint]] {
            lines.map { line in
                line.map { CGPoint(x: square.minX + $0.x * side, y: square.minY + $0.y * side) }
            }
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = posterScale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [
                shaded(request.tint, by: posterTopShade).cgColor,
                shaded(request.tint, by: posterBottomShade).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) {
                context.cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: 0, y: size.height),
                    options: []
                )
            }
            draw(
                trail: placed(request.shape.trail),
                walked: placed(request.shape.walked),
                line: .white,
                casing: UIColor.black.withAlphaComponent(posterCasingOpacity),
                unit: size.width / pointWidth,
                in: context.cgContext
            )
        }
    }

    private static let posterTopShade: CGFloat = 0.3
    private static let posterBottomShade: CGFloat = 0.72
    private static let posterCasingOpacity: CGFloat = 0.25

    /// `color` mixed with black, `amount` of the way there.
    static func shaded(_ color: UIColor, by amount: CGFloat) -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return color }
        let kept = 1 - amount
        return UIColor(red: red * kept, green: green * kept, blue: blue * kept, alpha: 1)
    }

    /// The trail, faint where the walk did not cover it, with the covered
    /// stretches firm over it, a dot where it starts and a ring where it
    /// ends. With nothing covered to draw, the whole trail is firm: a trail
    /// edited since the walk, as ``WalkShareRouteBox`` draws it.
    private static func draw(
        trail: [[CGPoint]],
        walked: [[CGPoint]],
        line: UIColor,
        casing: UIColor,
        unit: CGFloat,
        in context: CGContext
    ) {
        let width = lineWidth * unit
        let edge = casingWidth * unit
        context.setLineCap(.round)
        context.setLineJoin(.round)
        func stroke(_ lines: [[CGPoint]], _ color: UIColor, _ width: CGFloat) {
            guard !lines.isEmpty else { return }
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            for points in lines {
                context.addLines(between: points)
            }
            context.strokePath()
        }
        if walked.isEmpty {
            stroke(trail, casing, width + edge * 2)
            stroke(trail, line, width)
        } else {
            let faint = width * faintWidthShare
            stroke(trail, casing.withAlphaComponent(faintOpacity), faint + edge * 2)
            stroke(trail, line.withAlphaComponent(faintOpacity), faint)
            stroke(walked, casing, width + edge * 2)
            stroke(walked, line, width)
        }
        let radius = width * dotRadiusShare
        func dot(at center: CGPoint, fill: UIColor, ring: UIColor) {
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.setFillColor(fill.cgColor)
            context.fillEllipse(in: rect)
            context.setStrokeColor(ring.cgColor)
            context.setLineWidth(edge * dotRingShare)
            context.strokeEllipse(in: rect)
        }
        guard let start = trail.first?.first, let finish = trail.last?.last else { return }
        // A loop ends on its start, and one mark says both.
        if hypot(finish.x - start.x, finish.y - start.y) > radius * 2 {
            dot(at: finish, fill: casing.withAlphaComponent(1), ring: line)
        }
        dot(at: start, fill: line, ring: casing.withAlphaComponent(1))
    }

    /// `points` without the ones closer than ``minimumStep`` to the last one
    /// kept, always keeping both ends.
    private static func thinned(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2, let last = points.last else { return points }
        var kept = [points[0]]
        kept.reserveCapacity(points.count)
        for point in points.dropFirst().dropLast() {
            guard let previous = kept.last else { continue }
            if hypot(point.x - previous.x, point.y - previous.y) >= minimumStep {
                kept.append(point)
            }
        }
        kept.append(last)
        return kept
    }
}
