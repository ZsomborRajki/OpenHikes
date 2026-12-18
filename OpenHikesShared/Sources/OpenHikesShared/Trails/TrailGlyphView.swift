//
//  TrailGlyphView.swift
//  OpenHikesShared
//
//  Draws a trail as a stroked line fitted to the view's bounds, with an
//  optional dot at the last-known position — no basemap, no image assets, no
//  network. This is the iOS widget's fallback whenever a rendered basemap
//  isn't available yet: the first seconds after a trail is selected, offline,
//  or if a snapshot render failed. See ``TrailMapView``, which draws this
//  instead of a map in exactly those cases.
//
//  The fit-to-bounds projection here is what makes it a good fallback rather
//  than a degraded one: with no basemap to line up against, the trail is free
//  to fill the whole frame at whatever scale shows it best.
//

import SwiftUI

/// Internal, and it used to be public for a reason that stopped being true.
///
/// The watch app drew with this directly in its first version, because there
/// was no basemap to render against — a rendered snapshot is hundreds of
/// kilobytes crossing a Bluetooth link for a screen an inch wide, and a tile
/// cache is not something that belongs on a watch. A line fitted to the bounds
/// was what a watch had room to show.
///
/// It has a real map now: ``TrailMapScreen`` draws an Apple `Map` with a
/// `MapPolyline` over it, tuned for hiking, and nothing on the wrist reaches
/// for this any more. So the only caller left is ``TrailMapView``, one file
/// over, which draws this instead of a map on iOS whenever a rendered basemap
/// is not available — the first seconds after a trail is selected, offline, or
/// after a render failed.
struct TrailGlyphView: View {
    private let polyline: [SharedTrailSnapshot.CodableCoordinate]
    /// ``SharedTrailSnapshot/pauseIndices``, into `polyline`.
    private let pauseIndices: [Int]
    private let liveFix: SharedTrailSnapshot.CodableCoordinate?
    private let tint: Color
    private let lineWidth: CGFloat
    private let showsFixDot: Bool
    private let marks: TrailStroke.Marks

    init(
        polyline: [SharedTrailSnapshot.CodableCoordinate],
        tint: Color,
        pauseIndices: [Int] = [],
        liveFix: SharedTrailSnapshot.CodableCoordinate? = nil,
        lineWidth: CGFloat = 3,
        showsFixDot: Bool = true,
        marks: TrailStroke.Marks = .unmarked
    ) {
        self.polyline = polyline
        self.pauseIndices = pauseIndices
        self.liveFix = liveFix
        self.tint = tint
        self.lineWidth = lineWidth
        self.showsFixDot = showsFixDot
        self.marks = marks
    }

    var body: some View {
        Canvas { context, size in
            guard polyline.count > 1,
                  let projected = Self.project(polyline: polyline, liveFix: liveFix, into: size, inset: lineWidth * 2)
            else { return }

            TrailStroke.draw(
                TrailStroke.Pieces(points: projected.points, pauseIndices: pauseIndices),
                liveFixPoint: showsFixDot ? projected.liveFixPoint : nil,
                style: TrailStroke.Style(tint: tint, lineWidth: lineWidth, casing: .offMap),
                marks: marks,
                in: &context
            )
        }
    }

    // Minimum cos(latitude) to prevent degenerate near-polar bounding boxes from
    // blowing up the projection scale.
    static let minCosLat: Double = 0.15
    // Near-zero floor for bounding-box extents, preventing division by zero on
    // single-point or perfectly vertical/horizontal routes.
    static let minBoundsExtent: Double = 1e-9

    struct Projected {
        let points: [CGPoint]
        let liveFixPoint: CGPoint?
    }

    /// Projects lat/lon into a 2D shape fitted to `size`, using a simple
    /// equirectangular approximation around the route's own center latitude —
    /// indistinguishable from a true projection at trail scale, and the right
    /// choice here precisely *because* nothing else has to agree with it.
    /// (``TrailMapView``, which must line up with a rendered map, projects
    /// through ``Mercator`` instead.)
    ///
    /// Internal rather than private so ``TrailGlyphProjectionTests`` can hold
    /// it to exact outputs: it is the only maths in the widget's fallback, it
    /// divides by three separately-floored quantities, and a canvas cannot be
    /// asked afterwards where it put the line.
    ///
    /// Longitude is unwrapped before anything is measured: every point, the
    /// live fix included, is placed the short way round from the middle of the
    /// narrowest arc holding the route — the one ``UnitMercatorRect`` bounds
    /// the basemap with. Raw longitudes would read a step from 179.99° to
    /// -179.99° as nearly a whole world westward, and fit that instead.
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
        // The box refuses a route with a non-finite coordinate in it. Any
        // point of the route is a good enough reference for one of those,
        // whose line is already broken where that coordinate falls.
        let centerLon = UnitMercatorRect(bounding: polyline)
            .map { Mercator.longitude(unitX: $0.originX + $0.width / 2) } ?? first.longitude

        func flat(_ c: SharedTrailSnapshot.CodableCoordinate) -> CGPoint {
            let longitude = centerLon + WatchGeodesy.normalizedLongitudeDelta(c.longitude - centerLon)
            // Screen y grows downward; latitude grows north, so flip it.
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
        // Centre on what is actually drawn, which for a route with no extent
        // at all is a point. Centring on the *floored* extents instead would
        // multiply the 1e-9 floor by the enormous scale that same floor
        // produced and get back a full available width, putting a hiker who
        // is standing still — every fix identical — in the top-left corner
        // rather than in the middle of the glyph.
        let originX = (size.width - (maxX - minX) * scale) / 2
        let originY = (size.height - (maxY - minY) * scale) / 2

        func fit(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: originX + (pt.x - minX) * scale, y: originY + (pt.y - minY) * scale)
        }

        return Projected(points: rawPoints.map(fit), liveFixPoint: liveFix.map { fit(flat($0)) })
    }
}

/// The trail line and position dot themselves, once someone else has decided
/// where the points go. Shared by ``TrailGlyphView`` (fit-to-bounds, no
/// basemap) and ``TrailMapView`` (Mercator, registered to a rendered map) so
/// the trail reads identically on every surface regardless of what's under it.
enum TrailStroke {
    /// How faint a paused stretch is: the phone's and the watch's paused
    /// alpha, so the three surfaces say "not trail" alike.
    static let pausedOpacity: Double = 0.4

    /// The lines to stroke: each walked run as trail, and each paused stretch
    /// between them as a pause — see ``TrailRuns``. A line with no pause is
    /// one walked run of every point, which is what was drawn before pauses
    /// were (#1034).
    struct Pieces: Equatable {
        let walked: [[CGPoint]]
        let paused: [[CGPoint]]
        /// Where the line starts and where it ends, whatever kind of leg
        /// leaves the one and arrives at the other: where its end marks go.
        let start: CGPoint?
        let end: CGPoint?

        /// - Parameter pauseIndices: the indices into `points` of the points
        ///   a pause arrives at — ``SharedTrailSnapshot/pauseIndices``.
        init(points: [CGPoint], pauseIndices: [Int]) {
            let runs = TrailRuns(pointCount: points.count, pauseIndices: pauseIndices)
            walked = runs.walkedRuns.map { Array(points[$0]) }
            paused = runs.pausedStretches.map { Array(points[$0]) }
            start = points.first
            end = points.last
        }
    }

    /// What is drawn on a line beside the line itself. Nothing, unless a
    /// caller asks: the Trail Stats widget's panel and the previews draw the
    /// line as they always did.
    struct Marks: Equatable {
        static let unmarked = Self()

        /// Which of the line's ends are marked.
        var ends: TrailEndMarks = .neither
        /// Where the hiker has got to, so the way behind them is drawn at
        /// the line's width and the way ahead thinner. `nil` draws the whole
        /// line alike.
        var wayBehind: TrailWayBehind?
    }

    /// The border under a line and round its marks, which follows the map the
    /// line is on as the app's own lines do: dark on a light map, where a
    /// white one is lost against snow and pale meadow, and white on a dark
    /// one.
    enum Casing: Equatable, CaseIterable {
        /// Over a flat fill, where a border on the line would only add fuzz.
        /// The marks keep a white ground of their own, to stand apart from
        /// the line they are on.
        case offMap
        case onDarkMap
        case onLightMap

        init(map appearance: TrailBasemapAppearance) {
            self = appearance == .dark ? .onDarkMap : .onLightMap
        }

        /// The border under the line, or `nil` for none.
        var line: Color? {
            switch self {
            case .offMap: nil
            case .onDarkMap: .white.opacity(Metrics.lightCasingOpacity)
            case .onLightMap: .black.opacity(Metrics.darkCasingOpacity)
            }
        }

        /// The ground a mark stands on.
        var mark: Color {
            switch self {
            case .offMap, .onDarkMap: .white
            case .onLightMap: .black.opacity(Metrics.darkCasingOpacity)
            }
        }
    }

    /// How a line is stroked: its color, its width, and the border under it.
    struct Style {
        let tint: Color
        let lineWidth: CGFloat
        /// None over a flat background where it would only add fuzz; one
        /// over map imagery, where a bare stroke loses contrast the moment
        /// it crosses a road or a patch of scrub, in the shade that stands
        /// out on that map — see ``Casing``.
        let casing: Casing
    }

    /// The sizes of what ``draw(_:liveFixPoint:style:marks:in:)`` puts on the
    /// line, each as a share of the line's width so that every family draws
    /// the same picture at its own scale. ``Reach`` reads them to say how
    /// much room the picture takes.
    enum Metrics {
        static let lightCasingOpacity: Double = 0.85
        static let darkCasingOpacity: Double = 0.8
        static let casingWidthBonus: CGFloat = 2.5
        /// The way ahead beside the way behind: thin enough to read as not
        /// yet walked, wide enough to stay a line over a busy map. Its
        /// border is thinner too, or a dark one is all that is seen of it.
        static let aheadWidthShare: CGFloat = 0.5
        static let aheadCasingWidthBonus: CGFloat = 1.6
        static let fixRingShare: CGFloat = 2.6
        static let fixDotShare: CGFloat = 1.6
        /// The dark rim round the hiker's white ring on a light map.
        static let fixRimBonus: CGFloat = 1.5
        /// The start: a ring, white inside, so it is not taken for the
        /// hiker's filled dot.
        static let startCasingShare: CGFloat = 2.5
        static let startRingShare: CGFloat = 1.9
        static let startHoleShare: CGFloat = 0.9
        /// The end: a square stood on its corner, from its middle to a corner.
        static let endCasingShare: CGFloat = 1.45
        static let endMarkShare: CGFloat = 0.95
        /// How near its start a line has to end to be a loop, marked once.
        static let loopShare: CGFloat = 3
    }

    /// - Parameters:
    ///   - pieces: the line, cut at its pauses. The paused stretches are
    ///     drawn faded and dotted, under the trail and without its casing,
    ///     because a drive between two walked pieces is not trail (#962) and
    ///     must not look like it.
    ///   - marks: the line's ends, and the way behind the hiker drawn apart
    ///     from the way ahead — see ``Marks``.
    static func draw(
        _ pieces: Pieces,
        liveFixPoint: CGPoint?,
        style: Style,
        marks: Marks,
        in context: inout GraphicsContext
    ) {
        guard !pieces.walked.isEmpty || !pieces.paused.isEmpty else { return }
        let tint = style.tint, lineWidth = style.lineWidth, casing = style.casing

        // One path a pass, holding every piece as a subpath of its own
        // (`addLines` starts one), stroked once: one stroke paints where its
        // pieces overlap once, as the single line did. Stroked piece by
        // piece, an out-and-back paused at the top, two runs along the same
        // trail, came out darker there than the tint the hiker chose.
        func path(_ lines: [[CGPoint]]) -> Path {
            var drawn = Path()
            for line in lines { drawn.addLines(line) }
            return drawn
        }
        func rounded(_ width: CGFloat) -> StrokeStyle {
            StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        }
        // With no hiker on it the whole line is drawn as the way behind is:
        // at the line's own width.
        let split = marks.wayBehind.map { pieces.split(at: $0, near: liveFixPoint) }
        let behind = path(split?.behind ?? pieces.walked)
        let ahead = path(split?.ahead ?? [])
        let aheadWidth = lineWidth * Metrics.aheadWidthShare

        // Dots a line's width across and two apart: a dash shorter than its
        // round caps is drawn as a dot.
        let dotted = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: [0.5, lineWidth * 2])
        context.stroke(path(pieces.paused), with: .color(tint.opacity(pausedOpacity)), style: dotted)
        // The casing under every run's line, so where two runs cross the
        // casing does not cut through either line.
        if let border = casing.line {
            laidOnce(border, in: context) { layer, halo in
                layer.stroke(ahead, with: halo, style: rounded(aheadWidth + Metrics.aheadCasingWidthBonus))
                layer.stroke(behind, with: halo, style: rounded(lineWidth + Metrics.casingWidthBonus))
            }
        }
        // The way ahead first, so the way behind runs over it where a route
        // doubles back along its own ground.
        laidOnce(tint, in: context) { layer, color in
            layer.stroke(ahead, with: color, style: rounded(aheadWidth))
            layer.stroke(behind, with: color, style: rounded(lineWidth))
        }

        drawEnds(marks.ends, of: pieces, tint: tint, lineWidth: lineWidth, ground: casing.mark, in: &context)

        guard let dot = liveFixPoint else { return }
        // The hiker keeps a white ring on every map, as a position does. On
        // a light one the ring gets the line's dark border, or it is lost
        // wherever the hiker stands off the line.
        let ring = lineWidth * Metrics.fixRingShare
        if casing == .onLightMap {
            context.fill(disc(at: dot, diameter: ring + Metrics.fixRimBonus), with: .color(casing.mark))
        }
        context.fill(disc(at: dot, diameter: ring), with: .color(.white))
        context.fill(disc(at: dot, diameter: lineWidth * Metrics.fixDotShare), with: .color(tint))
    }

    /// Strokes that are one line, painted as one: drawn solid into a layer
    /// of their own, which is then laid down at the color's opacity.
    ///
    /// The way behind and the way ahead are two strokes, and an out-and-back
    /// runs the one over the other. Each stroked in a tint the hiker made
    /// see-through, the shared ground took the tint twice and came out
    /// darker than the rest of the line, as two runs stroked apart once did
    /// (see `path` above).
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

    /// The start as a ring and the end as a square stood on its corner, each
    /// on a ground of its own, in the line's border's shade, so that it
    /// holds over a map and over the line it stands on.
    ///
    /// The ends are the route's, as it is stored, and not the walk's: a
    /// hiker walking a route back to front arrives at the ring. The thin
    /// line ahead of them says which way they are going.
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
