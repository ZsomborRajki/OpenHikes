//
//  DirectionalPolylineRenderer.swift
//  OpenHikes
//
//  Draws the route line, its border, its colored stretches and the chevrons
//  that point the way it was walked, all in one pass.
//
//  The dashes are `MKPolylineRenderer`'s own. The colored stretches are drawn
//  here rather than as overlays because the line under them has to be gone,
//  not covered, or a translucent route shows its own color through them and a
//  dashed one its own dashes. ``RouteChevronField`` keeps a route that comes
//  home the way it went out from stamping two opposed chevrons on every metre.
//

import Algorithms
import MapKit
import OpenHikesData
import os
#if canImport(UIKit)
import UIKit
private typealias LineColor = UIColor
#elseif canImport(AppKit)
import AppKit
private typealias LineColor = NSColor
#endif

nonisolated final class DirectionalPolylineRenderer: MKPolylineRenderer {
    /// The hike's chosen line pattern.
    var pattern: RouteLinePattern = .default {
        didSet {
            invalidateBorderLine()
            invalidateShadeLines()
            invalidateRunLines()
        }
    }

    /// The hike's border color. A clear one draws nothing.
    ///
    /// Behind a lock because it changes on the main thread while MapKit draws on
    /// its own. It is written before the copies built from it are dropped, and
    /// each copy is built under its own lock from the color read there, so none
    /// in the old color outlives the change.
    var borderColor: CGColor? {
        get { heldBorderColor.withLockUnchecked { $0 } }
        set {
            let changed = heldBorderColor.withLockUnchecked { color in
                guard color != newValue else { return false }
                color = newValue
                return true
            }
            guard changed else { return }
            invalidateBorderLine()
            invalidateShadeLines()
            invalidateRunLines()
        }
    }

    private let heldBorderColor = OSAllocatedUnfairLock<CGColor?>(uncheckedState: nil)

    override var lineWidth: CGFloat {
        didSet {
            invalidateBorderLine()
            invalidateShadeLines()
            invalidateRunLines()
        }
    }

    // The rest of the stroke, which a paused line's runs copy.
    #if canImport(UIKit)
    override var strokeColor: UIColor? {
        didSet { invalidateRunLines() }
    }
    #else
    override var strokeColor: NSColor? {
        didSet { invalidateRunLines() }
    }
    #endif

    override var lineCap: CGLineCap {
        didSet { invalidateRunLines() }
    }

    override var lineJoin: CGLineJoin {
        didSet { invalidateRunLines() }
    }

    // MapKit's own type, optional and Objective-C.
    // swiftlint:disable:next legacy_objc_type discouraged_optional_collection
    override var lineDashPattern: [NSNumber]? {
        didSet { invalidateRunLines() }
    }

    override var lineDashPhase: CGFloat {
        didSet { invalidateRunLines() }
    }

    /// The walked runs a paused line is stroked as, behind a lock as
    /// ``shadeState`` is. See `DirectionalPolylineRenderer+Pauses.swift`.
    let runState = OSAllocatedUnfairLock<RunState>(uncheckedState: RunState())

    /// One stretch of the line drawn in a color of its own.
    struct Shade {
        let polyline: MKPolyline
        let color: CGColor
    }

    /// Behind a lock because every draw reads these on MapKit's tile threads
    /// while the main thread replaces them.
    private let shadeState = OSAllocatedUnfairLock<ShadeState>(uncheckedState: ShadeState())

    var shades: [Shade] {
        shadeState.withLockUnchecked { $0.shades }
    }

    func setShades(_ shades: [Shade]) {
        shadeState.withLockUnchecked { state in
            state.shades = shades
            state.built = nil
        }
    }

    /// The border's copy of the line, a ``RouteBorderLine``.
    ///
    /// Built by the first draw that needs it and never changed: several tile
    /// threads draw at once, so a change of style drops the copy and the next
    /// draw builds another. Not when the style is set, because it is sized by
    /// `contentScaleFactor`, which MapKit sets only once the renderer is on a
    /// map.
    private let borderLine = OSAllocatedUnfairLock<(scale: CGFloat, line: MKPolylineRenderer)?>(
        uncheckedState: nil
    )

    /// The chevron geometry for one draw pass, in the map points the renderer
    /// draws in.
    private struct ChevronPlan {
        let spacing: Double
        let halfLength: Double
        let halfWidth: Double
        let strokeWidth: Double
        /// How far a segment's bounding box grows before it is tested against the
        /// visible rect, for a chevron reaching over the edge.
        let pad: Double
        let retraceClearance: Double
        let overlapClearance: Double

        /// `nil` at a zoom scale that leaves nothing to place.
        init?(metrics: RouteChevronMetrics, zoomScale: Double) {
            guard zoomScale > 0 else { return nil }
            spacing = metrics.spacing / zoomScale
            guard spacing > 0, spacing.isFinite else { return nil }
            halfLength = metrics.halfLength / zoomScale
            halfWidth = metrics.halfWidth / zoomScale
            strokeWidth = metrics.strokeWidth / zoomScale
            pad = (halfLength + halfWidth) * 2
            retraceClearance = metrics.retraceClearance / zoomScale
            overlapClearance = metrics.overlapClearance / zoomScale
        }
    }

    private struct ChevronPass {
        let plan: ChevronPlan
        let mapRect: MKMapRect
        /// Carried across segments, so the spacing is uniform along the whole path
        /// rather than starting over at every vertex.
        var carry: Double
        var placed: RouteChevronField
        var tint: ChevronTint

        init(plan: ChevronPlan, mapRect: MKMapRect, tint: ChevronTint) {
            self.plan = plan
            self.mapRect = mapRect
            self.tint = tint
            carry = plan.spacing
            placed = RouteChevronField(retrace: plan.retraceClearance, crossing: plan.overlapClearance)
        }
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let layers = pattern.drawsLine ? shadeLayers(forScale: contentScaleFactor) : nil
        let isolation = isolationBounds(for: layers, in: mapRect, zoomScale: zoomScale)
        if let isolation { context.beginTransparencyLayer(in: isolation, auxiliaryInfo: nil) }
        if let borderColor, borderColor.alpha > 0 {
            drawBorder(borderColor, in: mapRect, zoomScale: zoomScale, context: context)
        }
        // The dashes are ordinary stroke properties, which the inherited draw
        // honors. Only `arrowheads`, which has no line, opts out.
        var tint = ChevronTint(color: arrowColor(on: strokeColor))
        if let layers {
            strokeLine(mapRect, zoomScale: zoomScale, in: context)
            drawShades(layers, in: mapRect, zoomScale: zoomScale, context: context, isolation: isolation)
            // Every stretch rather than the ones in this rect: a chevron reaches
            // into a tile its stretch is not in, and must be one color on both
            // sides.
            tint.stretches = layers.lines
            tint.tolerance = Double(lineWidth * contentScaleFactor / zoomScale) / 2
        }
        if isolation != nil { context.endTransparencyLayer() }
        strokeChevrons(in: mapRect, zoomScale: zoomScale, context: context, tint: tint, widenedBy: 0)
    }

    /// The border, drawn under the marks it outlines: the line again, wider, with
    /// the line itself cleared back out of it, and each chevron widened.
    ///
    /// Both are scaled by `contentScaleFactor` as well as by the zoom, as MapKit
    /// scales the line itself: see ``RouteBorderLine``.
    private func drawBorder(
        _ color: CGColor,
        in mapRect: MKMapRect,
        zoomScale: MKZoomScale,
        context: CGContext
    ) {
        let scale = contentScaleFactor
        // A paused line is outlined round its walked runs instead.
        if pattern.drawsLine, !strokeRunBorders(mapRect, zoomScale: zoomScale, in: context) {
            borderLine(forScale: scale).draw(mapRect, zoomScale: zoomScale, in: context)
            // Clears what the line covers and leaves a ring, so a translucent
            // line shows the map through it rather than the border. The line is
            // drawn again straight after.
            context.saveGState()
            context.setBlendMode(.clear)
            super.draw(mapRect, zoomScale: zoomScale, in: context)
            context.restoreGState()
        }
        let border = CGFloat(RouteBorder.width(forLineWidth: Double(lineWidth))) * scale / zoomScale
        strokeChevrons(
            in: mapRect,
            zoomScale: zoomScale,
            context: context,
            tint: ChevronTint(color: color),
            widenedBy: border * 2
        )
    }

    private func invalidateBorderLine() {
        borderLine.withLockUnchecked { $0 = nil }
    }

    /// The border's copy of the line at `scale`: the one built already if it
    /// still fits, or a new one.
    private func borderLine(forScale scale: CGFloat) -> MKPolylineRenderer {
        borderLine.withLockUnchecked { built in
            if let built, built.scale == scale { return built.line }
            let line = makeBorderLine(for: polyline, scale: scale)
            built = (scale, line)
            return line
        }
    }

    /// A copy of `polyline` drawn as the border round it. Also what outlines each
    /// colored stretch, so it takes the polyline.
    func makeBorderLine(for polyline: MKPolyline, scale: CGFloat) -> MKPolylineRenderer {
        let width = Double(lineWidth)
        return RouteBorderLine.make(
            for: polyline,
            lineWidth: width,
            dashes: pattern.dashLengths(forWidth: width),
            cap: pattern.lineCap,
            color: borderColor,
            scale: scale
        )
    }

    /// One pass of chevrons along the whole line, `widenedBy` map points wider
    /// for the pass that draws their outline. Placement depends only on the line
    /// and the zoom, so both passes place the same chevrons.
    private func strokeChevrons(
        in mapRect: MKMapRect,
        zoomScale: MKZoomScale,
        context: CGContext,
        tint: ChevronTint,
        widenedBy extraWidth: CGFloat
    ) {
        guard let metrics = pattern.chevronMetrics(forWidth: Double(lineWidth)) else { return }
        guard let polyline = overlay as? MKPolyline, polyline.pointCount > 1 else { return }
        let count = polyline.pointCount
        let points = polyline.points()

        // Convert screen-point sizes into map-point space for this zoom level.
        guard let plan = ChevronPlan(metrics: metrics, zoomScale: Double(zoomScale)) else { return }

        context.setLineWidth(CGFloat(plan.strokeWidth) + extraWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // The stroke above may have left a dash pattern on the context.
        context.setLineDash(phase: 0, lengths: [])
        context.setStrokeColor(tint.color)

        var pass = ChevronPass(plan: plan, mapRect: mapRect, tint: tint)
        // No chevron along a pause, which is not trail.
        let paused = pausedLegs
        for i in 1..<count where !paused.contains(i - 1) {
            drawChevrons(from: points[i - 1], to: points[i], context: context, pass: &pass)
        }
    }

    private func drawChevrons(
        from a: MKMapPoint,
        to b: MKMapPoint,
        context: CGContext,
        pass: inout ChevronPass
    ) {
        let plan = pass.plan
        let dx = b.x - a.x, dy = b.y - a.y
        let segLength = (dx * dx + dy * dy).squareRoot()
        if segLength == 0 { return }

        // A segment outside the visible rect is skipped, but still advances the
        // spacing, so chevrons stay evenly placed.
        let segRect = MKMapRect(
            x: min(a.x, b.x) - plan.pad,
            y: min(a.y, b.y) - plan.pad,
            width: abs(dx) + 2 * plan.pad,
            height: abs(dy) + 2 * plan.pad
        )
        guard pass.mapRect.intersects(segRect) else {
            // The closed form of the loop below: at deep zoom one long segment
            // off screen would otherwise mean millions of iterations.
            let steps = max(0, Int(((segLength - pass.carry) / plan.spacing).rounded(.down)) + 1)
            pass.carry = pass.carry + Double(steps) * plan.spacing - segLength
            return
        }

        let ux = dx / segLength, uy = dy / segLength   // unit direction
        var d = pass.carry
        while d <= segLength {
            let chevron = RouteChevron(x: a.x + ux * d, y: a.y + uy * d, ux: ux, uy: uy)
            // Ground an earlier chevron already covers.
            if pass.placed.claim(chevron) {
                if !pass.tint.stretches.isEmpty {
                    context.setStrokeColor(pass.tint.color(at: MKMapPoint(x: chevron.x, y: chevron.y)))
                }
                stroke(chevron, plan: plan, in: context)
            }
            d += plan.spacing
        }
        pass.carry = d - segLength
    }

    /// One chevron: from its left tail to its tip and on to its right tail.
    private func stroke(_ chevron: RouteChevron, plan: ChevronPlan, in context: CGContext) {
        let ux = chevron.ux, uy = chevron.uy
        let nx = -uy, ny = ux                          // unit normal
        let tip = point(
            for: MKMapPoint(
                x: chevron.x + ux * plan.halfLength,
                y: chevron.y + uy * plan.halfLength
            )
        )
        let left = point(
            for: MKMapPoint(
                x: chevron.x - ux * plan.halfLength + nx * plan.halfWidth,
                y: chevron.y - uy * plan.halfLength + ny * plan.halfWidth
            )
        )
        let right = point(
            for: MKMapPoint(
                x: chevron.x - ux * plan.halfLength - nx * plan.halfWidth,
                y: chevron.y - uy * plan.halfLength - ny * plan.halfWidth
            )
        )

        context.beginPath()
        context.move(to: left)
        context.addLine(to: tip)
        context.addLine(to: right)
        context.strokePath()
    }

    /// A gray that contrasts with the line, opaque so chevrons read on a
    /// translucent route. With no line to contrast against, the chevrons are the
    /// route and take its color.
    private func arrowColor(on line: LineColor?) -> CGColor {
        let stroke = line ?? .white
        if pattern.chevronsUseRouteTint { return stroke.cgColor }
        #if canImport(UIKit)
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        stroke.getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        let c = stroke.usingColorSpace(.sRGB) ?? .white
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
        #endif
        let luminance = RouteChevronShade.luminance(red: r, green: g, blue: b)
        return CGColor(
            gray: CGFloat(RouteChevronShade.gray(forLuminance: luminance)),
            alpha: CGFloat(RouteChevronShade.alpha)
        )
    }
}

// MARK: - Coloured stretches

nonisolated extension DirectionalPolylineRenderer {
    private struct ShadeState {
        var shades: [Shade] = []
        /// Built and dropped as ``borderLine`` is.
        var built: (scale: CGFloat, shading: Shading)?
    }

    /// Everything a draw needs to put the stretches down.
    private struct Shading {
        let lines: [ShadeLine]
        /// One per pair of neighboring stretches, `nil` where they do not blend.
        let blends: [RouteShadeBlend.Piece?]
        /// Whether any stretch is drawn at less than full alpha.
        let isTranslucent: Bool
    }

    /// A stretch's passes: a solid stroke that clears the line and its border
    /// out from under it, the stretch's own border, and the stretch in the
    /// pattern's dashes and cap.
    private struct ShadeLine {
        let polyline: MKPolyline
        let clear: MKPolylineRenderer
        let border: MKPolylineRenderer?
        let fill: MKPolylineRenderer
        /// The stretch's points, for ``ChevronTint`` to find a chevron on.
        let points: [MKMapPoint]
        let chevronColor: CGColor

        /// Whether `point` lies within `tolerance` map points of the stretch.
        func carries(_ point: MKMapPoint, within tolerance: Double) -> Bool {
            let bounds = polyline.boundingMapRect.insetBy(dx: -tolerance, dy: -tolerance)
            guard bounds.contains(point) else { return false }
            let squared = tolerance * tolerance
            return points.adjacentPairs().contains { a, b in
                Self.squaredDistance(from: point, toSegmentFrom: a, to: b) <= squared
            }
        }

        private static func squaredDistance(
            from point: MKMapPoint,
            toSegmentFrom a: MKMapPoint,
            to b: MKMapPoint
        ) -> Double {
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            let t = lengthSquared > 0
                ? min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared, 0), 1)
                : 0
            let x = a.x + t * dx - point.x, y = a.y + t * dy - point.y
            return x * x + y * y
        }
    }

    /// What each chevron of a pass is drawn in: one color along the whole line,
    /// and on a colored stretch the shade that contrasts with that color. Decided
    /// by the chevron's center, so one across the end of a stretch is one color.
    private struct ChevronTint {
        let color: CGColor
        var stretches: [ShadeLine] = []
        /// How far off a stretch a center may be and still be on it: half the
        /// line's width, in map points.
        var tolerance: Double = 0
        /// The stretch the last chevron was found on. Chevrons are placed in order,
        /// so asking it and the next first spares a search of every stretch, of
        /// which a line colored by steepness has hundreds.
        private var last = 0

        /// Spelled out because `last` is private: Swift 6.3, which CodeQL still
        /// builds with, makes the memberwise initializer private too.
        init(color: CGColor) {
            self.color = color
        }

        mutating func color(at point: MKMapPoint) -> CGColor {
            let near = last..<min(last + 2, stretches.count)
            guard let index = near.first(where: { stretches[$0].carries(point, within: tolerance) })
                ?? stretches.firstIndex(where: { $0.carries(point, within: tolerance) })
            else { return color }
            last = index
            return stretches[index].chevronColor
        }
    }

    /// The colored stretches, each over a hole cleared in the line for it.
    ///
    /// The hole is solid whatever the pattern, so the line's dashes do not show
    /// in the stretch's gaps, and butt-capped, so it does not bite into the next
    /// stretch. With a border it is the border's width, and the stretch is
    /// outlined afresh, or a dashed line's empty outlines would stay behind.
    ///
    /// Each stretch is a polyline of its own, and a renderer draws in map points
    /// from its own overlay's corner, so the context is moved by the distance
    /// between the two corners first.
    private func drawShades(
        _ shading: Shading,
        in mapRect: MKMapRect,
        zoomScale: MKZoomScale,
        context: CGContext,
        isolation: CGRect?
    ) {
        guard let reach = shading.lines.first.map({ Double($0.clear.lineWidth / zoomScale) }) else { return }
        let visible = mapRect.insetBy(dx: -reach, dy: -reach)
        // Every hole and border before any color: a stretch's border cuts its
        // inner hole back out, and would cut into the color of the stretch
        // beside it.
        for line in shading.lines where line.polyline.boundingMapRect.intersects(visible) {
            drawInPlace(of: line.polyline, context: context) {
                context.saveGState()
                context.setBlendMode(.clear)
                // The line's stroke leaves its dashes on the context, and a
                // renderer with none of its own does not take them off.
                context.setLineDash(phase: 0, lengths: [])
                line.clear.draw(mapRect, zoomScale: zoomScale, in: context)
                context.restoreGState()
                context.setLineDash(phase: 0, lengths: [])
                guard let border = line.border else { return }
                border.draw(mapRect, zoomScale: zoomScale, in: context)
                context.saveGState()
                context.setBlendMode(.clear)
                line.fill.draw(mapRect, zoomScale: zoomScale, in: context)
                context.restoreGState()
            }
        }
        // Copied rather than composited, so a blend over the ends it joins, two
        // round caps where stretches meet, or a leg that doubles back do not
        // double a translucent line's alpha. On the map a copy replaces the
        // basemap too, so a translucent line is drawn inside the layer
        // ``isolationBounds(for:in:zoomScale:)`` asks for.
        //
        // A line with gaps puts its colors down in a second layer inside that
        // one: its blends recolor the dashes beneath them, and with the borders
        // in the same layer would recolor those too.
        let gapped = !pattern.dashLengths(forWidth: Double(lineWidth)).isEmpty
        let fillLayer = gapped ? isolation : nil
        if let fillLayer { context.beginTransparencyLayer(in: fillLayer, auxiliaryInfo: nil) }
        let blendFloor = Double(lineWidth * contentScaleFactor / zoomScale)
        context.saveGState()
        context.setBlendMode(.copy)
        // In route order, each stretch and then the blend into it: where the
        // route doubles back, the later leg covers the earlier one.
        for (index, line) in shading.lines.enumerated() {
            if line.polyline.boundingMapRect.intersects(visible) {
                drawInPlace(of: line.polyline, context: context) {
                    context.setLineDash(phase: 0, lengths: [])
                    line.fill.draw(mapRect, zoomScale: zoomScale, in: context)
                }
            }
            // A piece no longer than the line is wide is a blot under the round
            // caps, and a long route seen whole has hundreds in a tile. And
            // never a recoloring outside the layer, where it reaches the map.
            if index > 0, !gapped || fillLayer != nil,
               let blend = shading.blends[index - 1], blend.bounds.intersects(visible),
               max(blend.bounds.size.width, blend.bounds.size.height) > blendFloor {
                drawBlend(blend, zoomScale: zoomScale, context: context)
            }
        }
        context.restoreGState()
        if fillLayer != nil { context.endTransparencyLayer() }
    }

    /// Where to draw the line's own passes into a transparency layer, or `nil`
    /// where they need none.
    ///
    /// The context MapKit hands a renderer is the tile every overlay at the
    /// line's level is drawn into, the basemap underneath. So a `.clear` clears
    /// the map and a `.copy` replaces it, and the empty grid shows white wherever
    /// what follows does not paint it back opaque: in a dashed stretch's gaps,
    /// and under a translucent line or stretch. A bitmap test drawing into an
    /// empty canvas cannot see it.
    ///
    /// Only then, because a layer is a bitmap the size of what it covers, made on
    /// every draw: a 768-pixel tile crossed by 2,000 points in a hundred
    /// stretches took 11.0 ms dashed against 10.2 without. Bounded by the line,
    /// so a tile it only crosses a corner of pays for that corner.
    private func isolationBounds(
        for shading: Shading?,
        in mapRect: MKMapRect,
        zoomScale: MKZoomScale
    ) -> CGRect? {
        let bordered = (borderColor?.alpha ?? 0) > 0
        let lineIsTranslucent = (strokeColor?.cgColor.alpha ?? 0) < 1
        let shaded = !(shading?.lines.isEmpty ?? true)
        let leavesHoles = (shaded && (!pattern.dashLengths(forWidth: Double(lineWidth)).isEmpty
            || shading?.isTranslucent == true))
            || (bordered && pattern.drawsLine && lineIsTranslucent)
        guard leavesHoles else { return nil }
        let stroke = strokeReach(lineWidth: lineWidth, zoomScale: zoomScale, outlined: bordered)
        let chevrons = pattern.chevronMetrics(forWidth: Double(lineWidth)).map { metrics in
            (metrics.halfLength + metrics.halfWidth + metrics.strokeWidth) * 2 / Double(zoomScale)
        } ?? 0
        let reach = stroke + chevrons
        let bounds = overlay.boundingMapRect.insetBy(dx: -reach, dy: -reach).intersection(mapRect)
        guard !bounds.isNull, !bounds.isEmpty else { return nil }
        return rect(for: bounds)
    }

    /// How much wider a dashed or dotted stretch's hole, and a blend's recoloring,
    /// is than what it covers: a pixel each side, or the anti-aliased rim of the
    /// line stays as a hairline along every gap. Only where there are gaps: a
    /// solid stretch covers its hole again, and outside a layer the extra pixel
    /// would be cleared out of the map.
    static let holeOverreach: CGFloat = 2

    private func invalidateShadeLines() {
        shadeState.withLockUnchecked { $0.built = nil }
    }

    /// The stretches' renderers at `scale`: the ones built already if they still
    /// fit, or new ones.
    private func shadeLayers(forScale scale: CGFloat) -> Shading {
        shadeState.withLockUnchecked { state in
            if let built = state.built, built.scale == scale { return built.shading }
            let width = Double(lineWidth)
            // swiftlint:disable:next legacy_objc_type
            let dashes = pattern.dashLengths(forWidth: width).map { NSNumber(value: $0 * scale) }
            let bordered = (borderColor?.alpha ?? 0) > 0
            let cleared = bordered ? width + RouteBorder.width(forLineWidth: width) * 2 : width
            let lines = state.shades.map { shade in
                let clear = MKPolylineRenderer(polyline: shade.polyline)
                clear.lineWidth = CGFloat(cleared) * scale + (dashes.isEmpty ? 0 : Self.holeOverreach)
                clear.lineJoin = .round
                clear.lineCap = .butt
                clear.strokeColor = .black
                let fill = MKPolylineRenderer(polyline: shade.polyline)
                fill.lineWidth = CGFloat(width) * scale
                fill.lineJoin = .round
                fill.lineCap = pattern.lineCap
                fill.lineDashPattern = dashes.isEmpty ? nil : dashes
                fill.strokeColor = LineColor(cgColor: shade.color)
                return ShadeLine(
                    polyline: shade.polyline,
                    clear: clear,
                    border: bordered ? makeBorderLine(for: shade.polyline, scale: scale) : nil,
                    fill: fill,
                    points: shade.polyline.mapPoints,
                    chevronColor: arrowColor(on: fill.strokeColor)
                )
            }
            let shading = Shading(
                lines: lines,
                blends: RouteShadeBlend.pieces(between: state.shades),
                isTranslucent: state.shades.contains { $0.color.alpha < 1 }
            )
            state.built = (scale, shading)
            return shading
        }
    }
}
