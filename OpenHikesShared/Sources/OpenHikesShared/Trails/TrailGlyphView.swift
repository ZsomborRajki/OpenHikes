//
//  TrailGlyphView.swift
//  OpenHikesShared
//
//  Draws a trail as a line fitted to the view's bounds, with a dot at the
//  last-known position. ``TrailMapView`` draws it where there is no rendered
//  basemap: just after a trail is selected, offline, or after a failed
//  render.
//

import SwiftUI

struct TrailGlyphView: View {
    private let polyline: [SharedTrailSnapshot.CodableCoordinate]
    private let pauseIndices: [Int]
    private let liveFix: SharedTrailSnapshot.CodableCoordinate?
    private let tint: Color
    private let lineWidth: CGFloat
    private let marks: TrailStroke.Marks

    init(
        polyline: [SharedTrailSnapshot.CodableCoordinate],
        tint: Color,
        pauseIndices: [Int] = [],
        liveFix: SharedTrailSnapshot.CodableCoordinate? = nil,
        lineWidth: CGFloat = 3,
        marks: TrailStroke.Marks = .unmarked
    ) {
        self.polyline = polyline
        self.pauseIndices = pauseIndices
        self.liveFix = liveFix
        self.tint = tint
        self.lineWidth = lineWidth
        self.marks = marks
    }

    var body: some View {
        Canvas { context, size in
            guard polyline.count > 1,
                  let projected = Self.project(polyline: polyline, liveFix: liveFix, into: size, inset: lineWidth * 2)
            else { return }

            TrailStroke.draw(
                TrailStroke.Pieces(points: projected.points, pauseIndices: pauseIndices),
                liveFixPoint: projected.liveFixPoint,
                style: TrailStroke.Style(tint: tint, lineWidth: lineWidth, casing: .offMap),
                marks: marks,
                in: &context
            )
        }
    }

    // Keeps a near-polar route from blowing up the projection scale.
    static let minCosLat: Double = 0.15
    // Prevents a division by zero on a single-point or perfectly straight
    // route.
    static let minBoundsExtent: Double = 1e-9

    struct Projected {
        let points: [CGPoint]
        let liveFixPoint: CGPoint?
    }

    /// Projects lat/lon into a 2D shape fitted to `size`, with an
    /// equirectangular approximation around the route's own center latitude:
    /// nothing else has to line up with it. Internal so
    /// ``TrailGlyphProjectionTests`` can hold it to exact outputs.
    ///
    /// Every point is placed the short way round from the middle of the arc
    /// ``UnitMercatorRect`` bounds the route with. Raw longitudes would read a
    /// step across the antimeridian as nearly a whole world.
    static func project(
        polyline: [SharedTrailSnapshot.CodableCoordinate],
        liveFix: SharedTrailSnapshot.CodableCoordinate?,
        into size: CGSize,
        inset: CGFloat
    ) -> Projected? {
        guard let first = polyline.first else { return nil }

        var minLat = first.latitude, maxLat = first.latitude
        for point in polyline {
            minLat = min(minLat, point.latitude); maxLat = max(maxLat, point.latitude)
        }
        let centerLat = (minLat + maxLat) / 2
        let cosLat = max(cos(centerLat * .pi / 180), Self.minCosLat)
        // The box refuses a route with a non-finite coordinate in it, whose
        // line is broken anyway: any point is a good enough reference.
        let centerLon = UnitMercatorRect(bounding: polyline)
            .map { Mercator.longitude(unitX: $0.originX + $0.width / 2) } ?? first.longitude

        func flat(_ c: SharedTrailSnapshot.CodableCoordinate) -> CGPoint {
            let longitude = centerLon + WatchGeodesy.normalizedLongitudeDelta(c.longitude - centerLon)
            return CGPoint(x: longitude * cosLat, y: -c.latitude)
        }

        let rawPoints = polyline.map(flat)
        var minX = rawPoints[0].x, maxX = rawPoints[0].x
        var minY = rawPoints[0].y, maxY = rawPoints[0].y
        for rawPoint in rawPoints {
            minX = min(minX, rawPoint.x); maxX = max(maxX, rawPoint.x)
            minY = min(minY, rawPoint.y); maxY = max(maxY, rawPoint.y)
        }
        let boundsWidth = max(maxX - minX, Self.minBoundsExtent)
        let boundsHeight = max(maxY - minY, Self.minBoundsExtent)
        let availableWidth = max(size.width - inset * 2, 1)
        let availableHeight = max(size.height - inset * 2, 1)
        let scale = min(availableWidth / boundsWidth, availableHeight / boundsHeight)
        // Center on what is actually drawn, not on the *floored* extents: the
        // floor times the scale it produced is a full width, and would put a
        // hiker who stands still in the corner.
        let originX = (size.width - (maxX - minX) * scale) / 2
        let originY = (size.height - (maxY - minY) * scale) / 2

        func fit(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: originX + (pt.x - minX) * scale, y: originY + (pt.y - minY) * scale)
        }

        return Projected(points: rawPoints.map(fit), liveFixPoint: liveFix.map { fit(flat($0)) })
    }
}

/// The trail line and position dot themselves, shared by ``TrailGlyphView``
/// and ``TrailMapView`` so the trail looks alike whatever is under it.
enum TrailStroke {
    /// The phone's and the watch's paused alpha.
    static let pausedOpacity: Double = 0.4

    /// The lines to stroke: each walked run as trail, and each paused stretch
    /// as a pause. See ``TrailRuns``.
    struct Pieces: Equatable {
        let walked: [[CGPoint]]
        let paused: [[CGPoint]]
        /// Whatever kind of leg leaves the one and arrives at the other.
        let start: CGPoint?
        let end: CGPoint?

        /// - Parameter pauseIndices: ``SharedTrailSnapshot/pauseIndices``, into
        ///   `points`.
        init(points: [CGPoint], pauseIndices: [Int]) {
            let runs = TrailRuns(pointCount: points.count, pauseIndices: pauseIndices)
            walked = runs.walkedRuns.map { Array(points[$0]) }
            paused = runs.pausedStretches.map { Array(points[$0]) }
            start = points.first
            end = points.last
        }
    }

    /// What is drawn on a line beside the line itself. Nothing, unless a caller
    /// asks.
    struct Marks: Equatable {
        static let unmarked = Self()

        var ends: TrailEndMarks = .neither
        /// The way behind the hiker is drawn at the line's width and the way
        /// ahead thinner. `nil` draws the whole line alike.
        var wayBehind: TrailWayBehind?
    }

    /// The border under a line and round its marks: dark on a light map, where
    /// a white one is lost against snow and pale meadow, and white on a dark
    /// one.
    enum Casing: Equatable, CaseIterable {
        /// Over a flat fill. The marks keep a white ground, to stand apart from
        /// the line.
        case offMap
        case onDarkMap
        case onLightMap

        init(map appearance: TrailBasemapAppearance) {
            self = appearance == .dark ? .onDarkMap : .onLightMap
        }

        var line: Color? {
            switch self {
            case .offMap: nil
            case .onDarkMap: .white.opacity(Metrics.lightCasingOpacity)
            case .onLightMap: .black.opacity(Metrics.darkCasingOpacity)
            }
        }

        var mark: Color {
            switch self {
            case .offMap, .onDarkMap: .white
            case .onLightMap: .black.opacity(Metrics.darkCasingOpacity)
            }
        }
    }

    struct Style {
        let tint: Color
        let lineWidth: CGFloat
        let casing: Casing
    }

    /// Each a share of the line's width, so every family draws the same picture
    /// at its own scale. ``Reach`` reads them to say how much room the picture
    /// takes.
    enum Metrics {
        static let lightCasingOpacity: Double = 0.85
        static let darkCasingOpacity: Double = 0.8
        static let casingWidthBonus: CGFloat = 2.5
        /// Thin enough to read as not yet walked, wide enough to stay a line
        /// over a busy map. Its border is thinner too, or a dark one is all
        /// that is seen of it.
        static let aheadWidthShare: CGFloat = 0.5
        static let aheadCasingWidthBonus: CGFloat = 1.6
        static let fixRingShare: CGFloat = 2.6
        static let fixDotShare: CGFloat = 1.6
        /// The dark rim round the hiker's white ring on a light map.
        static let fixRimBonus: CGFloat = 1.5
        /// A ring, white inside, so it is not taken for the hiker's filled dot.
        static let startCasingShare: CGFloat = 2.5
        static let startRingShare: CGFloat = 1.9
        static let startHoleShare: CGFloat = 0.9
        /// The end: a square stood on its corner, from its middle to a corner.
        static let endCasingShare: CGFloat = 1.45
        static let endMarkShare: CGFloat = 0.95
        /// How near its start a line has to end to be a loop, marked once.
        static let loopShare: CGFloat = 3
    }

    /// The paused stretches are drawn faded and dotted, without the casing,
    /// because a pause is not trail.
    static func draw(
        _ pieces: Pieces,
        liveFixPoint: CGPoint?,
        style: Style,
        marks: Marks,
        in context: inout GraphicsContext
    ) {
        guard !pieces.walked.isEmpty || !pieces.paused.isEmpty else { return }
        let tint = style.tint, lineWidth = style.lineWidth, casing = style.casing

        // One path a pass, stroked once, so ground two pieces share is painted
        // once: stroked piece by piece, an out-and-back came out darker there.
        func path(_ lines: [[CGPoint]]) -> Path {
            var drawn = Path()
            for line in lines { drawn.addLines(line) }
            return drawn
        }
        func rounded(_ width: CGFloat) -> StrokeStyle {
            StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        }
        let split = marks.wayBehind.map { pieces.split(at: $0, near: liveFixPoint) }
        let behind = path(split?.behind ?? pieces.walked)
        let ahead = path(split?.ahead ?? [])
        let aheadWidth = lineWidth * Metrics.aheadWidthShare

        // A dash shorter than its round caps is drawn as a dot.
        let dotted = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: [0.5, lineWidth * 2])
        context.stroke(path(pieces.paused), with: .color(tint.opacity(pausedOpacity)), style: dotted)
        // Under every run's line, so where two runs cross the casing cuts
        // through neither.
        if let border = casing.line {
            laidOnce(border, in: context) { layer, halo in
                layer.stroke(ahead, with: halo, style: rounded(aheadWidth + Metrics.aheadCasingWidthBonus))
                layer.stroke(behind, with: halo, style: rounded(lineWidth + Metrics.casingWidthBonus))
            }
        }
        // The way behind runs over the way ahead where a route doubles back.
        laidOnce(tint, in: context) { layer, color in
            layer.stroke(ahead, with: color, style: rounded(aheadWidth))
            layer.stroke(behind, with: color, style: rounded(lineWidth))
        }

        drawEnds(marks.ends, of: pieces, tint: tint, lineWidth: lineWidth, ground: casing.mark, in: &context)

        guard let dot = liveFixPoint else { return }
        // The hiker keeps a white ring on every map. On a light one it gets the
        // dark border, or it is lost off the line.
        let ring = lineWidth * Metrics.fixRingShare
        if casing == .onLightMap {
            context.fill(disc(at: dot, diameter: ring + Metrics.fixRimBonus), with: .color(casing.mark))
        }
        context.fill(disc(at: dot, diameter: ring), with: .color(.white))
        context.fill(disc(at: dot, diameter: lineWidth * Metrics.fixDotShare), with: .color(tint))
    }

    /// Strokes that are one line, painted as one: drawn solid into a layer,
    /// which is laid down at the color's opacity. Stroked apart in a
    /// see-through tint, ground they share would take the tint twice.
    private static func laidOnce(
        _ color: Color,
        in context: GraphicsContext,
        strokes: (inout GraphicsContext, GraphicsContext.Shading) -> Void
    ) {
        var solid = color.resolve(in: context.environment)
        var group = context
        group.opacity *= Double(solid.opacity)
        solid.opacity = 1
        let shading = GraphicsContext.Shading.color(Color(solid))
        group.drawLayer { layer in strokes(&layer, shading) }
    }

    /// The start as a ring and the end as a square stood on its corner. They
    /// are the route's ends as it is stored, not the walk's.
    private static func drawEnds(
        _ ends: TrailEndMarks,
        of pieces: Pieces,
        tint: Color,
        lineWidth: CGFloat,
        ground: Color,
        in context: inout GraphicsContext
    ) {
        guard ends != .neither, let start = pieces.start else { return }
        if ends == .both, let end = pieces.end,
           hypot(end.x - start.x, end.y - start.y) >= lineWidth * Metrics.loopShare {
            context.fill(diamond(at: end, reach: lineWidth * Metrics.endCasingShare), with: .color(ground))
            context.fill(diamond(at: end, reach: lineWidth * Metrics.endMarkShare), with: .color(tint))
        }
        context.fill(disc(at: start, diameter: lineWidth * Metrics.startCasingShare), with: .color(ground))
        context.fill(disc(at: start, diameter: lineWidth * Metrics.startRingShare), with: .color(tint))
        context.fill(disc(at: start, diameter: lineWidth * Metrics.startHoleShare), with: .color(.white))
    }

    private static func disc(at center: CGPoint, diameter: CGFloat) -> Path {
        Path(ellipseIn: CGRect(
            x: center.x - diameter / 2,
            y: center.y - diameter / 2,
            width: diameter,
            height: diameter
        ))
    }

    /// A square stood on its corner, `reach` from its middle to each corner.
    private static func diamond(at center: CGPoint, reach: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: center.x, y: center.y - reach))
        path.addLine(to: CGPoint(x: center.x + reach, y: center.y))
        path.addLine(to: CGPoint(x: center.x, y: center.y + reach))
        path.addLine(to: CGPoint(x: center.x - reach, y: center.y))
        path.closeSubpath()
        return path
    }
}

#Preview {
    TrailGlyphView(
        polyline: [
            .init(latitude: 37.3349, longitude: -122.0090),
            .init(latitude: 37.3372, longitude: -122.0060),
            .init(latitude: 37.3358, longitude: -122.0020),
            .init(latitude: 37.3400, longitude: -122.0005),
        ],
        tint: .green,
        liveFix: .init(latitude: 37.3372, longitude: -122.0060),
        lineWidth: 4
    )
    .frame(width: 160, height: 160)
    .padding()
}
