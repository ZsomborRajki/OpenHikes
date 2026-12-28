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

import MapKit
import OpenHikesData
import os
import UIKit

nonisolated final class DirectionalPolylineRenderer: MKPolylineRenderer {
    /// The hike's chosen line pattern.
    var pattern: RouteLinePattern = .default {
        didSet { forgetCopies() }
    }

    /// The hike's border color. A clear one draws nothing.
    ///
    /// Behind a lock because it changes on the main thread while MapKit draws on
    /// its own.
    var borderColor: CGColor? {
        get { heldBorderColor.withLockUnchecked { $0 } }
        set {
            let changed = heldBorderColor.withLockUnchecked { color in
                guard color != newValue else { return false }
                color = newValue
                return true
            }
            if changed { forgetCopies() }
        }
    }

    private let heldBorderColor = OSAllocatedUnfairLock<CGColor?>(uncheckedState: nil)

    override var lineWidth: CGFloat {
        didSet { forgetCopies() }
    }

    // MapKit's own properties, overridden only to notice a change.
    override var strokeColor: UIColor? {
        didSet { forgetCopies() }
    }

    override var lineCap: CGLineCap {
        didSet { forgetCopies() }
    }

    override var lineJoin: CGLineJoin {
        didSet { forgetCopies() }
    }

    // MapKit's own type, optional and Objective-C.
    // swiftlint:disable:next legacy_objc_type discouraged_optional_collection
    override var lineDashPattern: [NSNumber]? {
        didSet { forgetCopies() }
    }

    override var lineDashPhase: CGFloat {
        didSet { forgetCopies() }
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

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let layers = pattern.drawsLine ? shadeLayers(forScale: contentScaleFactor) : nil
        let isolation = isolationBounds(for: layers, in: mapRect, zoomScale: zoomScale)
        if let isolation { context.beginTransparencyLayer(in: isolation, auxiliaryInfo: nil) }
        let layout = chevrons(in: mapRect, zoomScale: zoomScale)
        if let borderColor, borderColor.alpha > 0 {
            drawBorder(in: mapRect, zoomScale: zoomScale, context: context)
            let border = CGFloat(RouteBorder.width(forLineWidth: Double(lineWidth))) * contentScaleFactor / zoomScale
            strokeChevrons(layout, context: context, tint: ChevronTint(color: borderColor), widenedBy: border * 2)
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
        strokeChevrons(layout, context: context, tint: tint, widenedBy: 0)
    }

    /// The line's outline, drawn before either the line or its chevrons.
    private func drawBorder(in mapRect: MKMapRect, zoomScale: MKZoomScale, context: CGContext) {
        guard pattern.drawsLine, !strokeRunBorders(mapRect, zoomScale: zoomScale, in: context) else { return }
        borderLine(forScale: contentScaleFactor).draw(mapRect, zoomScale: zoomScale, in: context)
        // Only a translucent stroke needs the inside of its outline cleared.
        // Clearing under an opaque one costs a full pass and punches through
        // the map at the stroke's anti-aliased edge.
        guard (strokeColor?.cgColor.alpha ?? 0) < 1 else { return }
        context.saveGState()
        context.setBlendMode(.clear)
        super.draw(mapRect, zoomScale: zoomScale, in: context)
        context.restoreGState()
    }

    /// Drops every prepared copy of the line, for the next draw to build what it
    /// needs. Whatever changes how the line is stroked calls this once the new
    /// value is in place: a copy is built under its own lock from the values read
    /// there, so none built from an old one is left when this returns.
    private func forgetCopies() {
        borderLine.withLockUnchecked { $0 = nil }
        shadeState.withLockUnchecked { $0.built = nil }
        runState.withLockUnchecked { $0.built = nil }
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
    /// walked run, so it takes the polyline.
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

    private func chevrons(in mapRect: MKMapRect, zoomScale: MKZoomScale) -> RouteChevrons? {
        guard let metrics = pattern.chevronMetrics(forWidth: Double(lineWidth)),
              polyline.pointCount > 1 else { return nil }
        return RouteChevrons(on: chevronPath(), in: mapRect, metrics: metrics, zoomScale: Double(zoomScale))
    }

    private func strokeChevrons(
        _ layout: RouteChevrons?,
        context: CGContext,
        tint: ChevronTint,
        widenedBy extraWidth: CGFloat
    ) {
        guard let layout, !layout.marks.isEmpty else { return }
        context.setLineWidth(CGFloat(layout.strokeWidth) + extraWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // The stroke above may have left a dash pattern on the context.
        context.setLineDash(phase: 0, lengths: [])
        context.setStrokeColor(tint.color)
        var colors = tint
        for mark in layout.marks {
            if !colors.stretches.isEmpty {
                context.setStrokeColor(colors.color(at: MKMapPoint(x: mark.x, y: mark.y)))
            }
            stroke(mark, plan: layout, in: context)
        }
    }

    /// One chevron: from its left tail to its tip and on to its right tail.
    private func stroke(_ chevron: RouteChevron, plan: RouteChevrons, in context: CGContext) {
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
    private func arrowColor(on line: UIColor?) -> CGColor {
        let stroke = line ?? .white
        if pattern.chevronsUseRouteTint { return stroke.cgColor }
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        stroke.getRed(&r, green: &g, blue: &b, alpha: &a)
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

    /// One style and the positions of all its stretches. The strokes
    /// themselves are made only when a tile needs them.
    private struct Shading {
        let lines: [ShadeLine]
        let style: ShadeStyle
        let isTranslucent: Bool

        func strokes(in visible: MKMapRect, blendFloor: Double) -> [ShadeStrokes] {
            var drawn: [ShadeStrokes] = []
            var previousWasVisible = false
            for (index, line) in lines.enumerated() {
                let intersects = line.bounds.intersects(visible)
                // A blend lies on its two stretches, but is painted with
                // the second. Its first half can reach a tile on its own.
                if intersects || previousWasVisible {
                    let previous = index > 0 ? lines[index - 1] : nil
                    drawn.append(line.strokes(after: previous, style: style, blendFloor: blendFloor))
                }
                previousWasVisible = intersects
            }
            return drawn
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
        guard !shading.lines.isEmpty else { return }
        let reach = Double(shading.style.clearWidth / zoomScale)
        let visible = mapRect.insetBy(dx: -reach, dy: -reach)
        let blendFloor = shading.style.width * shading.style.scale / zoomScale
        let drawn = shading.strokes(in: visible, blendFloor: blendFloor)
        // Every hole and border before any color: a stretch's border cuts its
        // inner hole back out, and would cut into the color of the stretch
        // beside it.
        for line in drawn where line.bounds.intersects(visible) {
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
        let gapped = !shading.style.dashes.isEmpty
        let fillLayer = gapped ? isolation : nil
        if let fillLayer { context.beginTransparencyLayer(in: fillLayer, auxiliaryInfo: nil) }
        context.saveGState()
        context.setBlendMode(.copy)
        // In route order, each stretch and then the blend into it: where the
        // route doubles back, the later leg covers the earlier one.
        for line in drawn {
            if line.bounds.intersects(visible) {
                drawInPlace(of: line.polyline, context: context) {
                    context.setLineDash(phase: 0, lengths: [])
                    line.fill.draw(mapRect, zoomScale: zoomScale, in: context)
                }
            }
            // A piece no longer than the line is wide is a blot under the round
            // caps, and a long route seen whole has hundreds in a tile. And
            // never a recoloring outside the layer, where it reaches the map.
            if !gapped || fillLayer != nil, let blend = line.blend, blend.bounds.intersects(visible),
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
        return layerRect(over: overlay.boundingMapRect, reach: stroke + chevrons, in: mapRect)
    }

    /// How much wider a dashed or dotted stretch's hole, and a blend's recoloring,
    /// is than what it covers: a pixel each side, or the anti-aliased rim of the
    /// line stays as a hairline along every gap. Only where there are gaps: a
    /// solid stretch covers its hole again, and outside a layer the extra pixel
    /// would be cleared out of the map.
    static let holeOverreach: CGFloat = 2

    /// A shared snapshot for the tiles at this display scale.
    private func shadeLayers(forScale scale: CGFloat) -> Shading {
        shadeState.withLockUnchecked { state in
            if let built = state.built, built.scale == scale { return built.shading }
            let width = Double(lineWidth)
            let style = ShadeStyle(pattern: pattern, width: width, scale: scale, border: borderColor)
            let hasMarks = pattern.drawsChevrons
            let lines = state.shades.map { shade in
                ShadeLine(shade, hasMarks: hasMarks, chevronColor: arrowColor(on: UIColor(cgColor: shade.color)))
            }
            let shading = Shading(
                lines: lines,
                style: style,
                isTranslucent: state.shades.contains { $0.color.alpha < 1 }
            )
            state.built = (scale, shading)
            return shading
        }
    }
}
