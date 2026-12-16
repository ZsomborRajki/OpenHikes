//
//  BorderedPolylineRenderer.swift
//  OpenHikes
//
//  A plain line with an outline: the trail being drawn in the maker, the red
//  line of a recording, and the shared hikes' lines in the Community tab. All
//  of them sit on the same basemaps a hike's own line does, and a hike's line
//  carries a black border by default — see ``RouteStyle/defaultBorder`` — so
//  these carry one too, or the line on top of a green valley is the only one
//  that disappears into it. Theirs is white over a map drawn dark, where
//  black is lost too: see `MapCoordinator+LineOutlines.swift`.
//
//  Drawn the way ``DirectionalPolylineRenderer`` draws a hike's border, and
//  from the same copy of the line, ``RouteBorderLine``: MapKit's own stroke,
//  wider, underneath, with the line's stroke cleared back out of it so a
//  translucent line shows the map through it rather than the border — inside
//  a layer of its own, so that clear does not take the map with it. Not that
//  renderer itself, because its dashes come from a ``RouteLinePattern`` and
//  these lines dash by what their state means — a leg being routed, a leg
//  that found no path, a recording's live tail — so the border here follows
//  the renderer's own `lineDashPattern`.
//

import MapKit
import OpenHikesData
import os
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

nonisolated final class BorderedPolylineRenderer: MKPolylineRenderer {
    /// The outline's colour, or `nil` — or a clear colour — for none.
    ///
    /// Held under the lock its copy of the line is kept under, with that
    /// copy, because it changes on the main thread while MapKit draws on
    /// its own: when the map turns over (`MapCoordinator+LineOutlines.swift`).
    /// A draw reads the two together and builds the copy from the colour it
    /// finds there, so it can neither read the colour as it is written nor
    /// put a copy in the old colour back after a change has cleared it.
    var borderColor: CGColor? {
        get { outline.withLockUnchecked { $0.color } }
        set {
            outline.withLockUnchecked { outline in
                guard outline.color != newValue else { return }
                outline = Outline(color: newValue)
            }
        }
    }

    override var lineWidth: CGFloat {
        didSet { invalidateBorderLine() }
    }

    // MapKit's own type, overridden only to notice a change.
    // swiftlint:disable:next legacy_objc_type discouraged_optional_collection
    override var lineDashPattern: [NSNumber]? {
        didSet { invalidateBorderLine() }
    }

    override var lineCap: CGLineCap {
        didSet { invalidateBorderLine() }
    }

    /// The outline's colour, and the border's copy of the line in it.
    private struct Outline {
        var color: CGColor?
        /// Built by the first draw that needs it, from ``color``, and never
        /// changed afterwards, for the reasons ``DirectionalPolylineRenderer``'s
        /// own copy gives. Dropped with any change it was built from.
        var line: (scale: CGFloat, line: MKPolylineRenderer)?
    }

    private let outline = OSAllocatedUnfairLock<Outline>(uncheckedState: Outline())

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        // One read of the outline for the whole draw — see ``borderColor``.
        let border = borderLine(forScale: contentScaleFactor)
        let isolation = border == nil ? nil : isolationBounds(in: mapRect, zoomScale: zoomScale)
        if let isolation { context.beginTransparencyLayer(in: isolation, auxiliaryInfo: nil) }
        if let border {
            context.saveGState()
            // MapKit can leave a dash on the context, which a copy drawn solid
            // would otherwise inherit.
            context.setLineDash(phase: 0, lengths: [])
            border.draw(mapRect, zoomScale: zoomScale, in: context)
            // The line's own stroke, clearing what it covers, so what is left
            // of the copy is a ring.
            context.setBlendMode(.clear)
            super.draw(mapRect, zoomScale: zoomScale, in: context)
            context.restoreGState()
        }
        super.draw(mapRect, zoomScale: zoomScale, in: context)
        if isolation != nil { context.endTransparencyLayer() }
    }

    /// Where to draw the line and its border into a transparency layer, or
    /// `nil` where they need none: under an opaque line. Asked only for a
    /// line drawn with a border.
    ///
    /// The context MapKit hands a renderer is the tile every overlay at the
    /// line's level is drawn into, the basemap's tiles first — see
    /// ``DirectionalPolylineRenderer``'s own `isolationBounds`. So the clear
    /// that makes the border's copy a ring clears the *map* under the line
    /// too. An opaque line paints all of it back; a translucent one is laid
    /// over the empty grid behind the tiles, which shows white, instead of
    /// over the map — a shared hike's faded line came out a flat pale
    /// stripe, the street names under it gone. Inside a layer the clear
    /// reaches only the copy this draw put there, and the layer is laid over
    /// the map as one.
    ///
    /// Only then, because the layer is a bitmap the size of what it covers,
    /// made on every draw — bounded by the line and its border, so a tile the
    /// line only crosses a corner of pays for that corner.
    private func isolationBounds(in mapRect: MKMapRect, zoomScale: MKZoomScale) -> CGRect? {
        guard (strokeColor?.cgColor.alpha ?? 0) < 1 else { return nil }
        let width = Double(lineWidth)
        let stroke = (width + RouteBorder.width(forLineWidth: width) * 2) * Double(contentScaleFactor / zoomScale)
        let bounds = overlay.boundingMapRect.insetBy(dx: -stroke, dy: -stroke).intersection(mapRect)
        guard !bounds.isNull, !bounds.isEmpty else { return nil }
        return rect(for: bounds)
    }

    private func invalidateBorderLine() {
        outline.withLockUnchecked { $0.line = nil }
    }

    /// The border's copy of the line for a renderer at `scale`, in the
    /// outline's colour, or `nil` for no outline. Built under the lock the
    /// colour is held under, from the colour held there.
    private func borderLine(forScale scale: CGFloat) -> MKPolylineRenderer? {
        outline.withLockUnchecked { outline in
            guard let color = outline.color, color.alpha > 0 else { return nil }
            if let built = outline.line, built.scale == scale { return built.line }
            let line = RouteBorderLine.make(
                for: polyline,
                lineWidth: Double(lineWidth),
                dashes: (lineDashPattern ?? []).map(\.doubleValue),
                cap: lineCap,
                color: color,
                scale: scale
            )
            outline.line = (scale, line)
            return line
        }
    }
}

/// The border's copy of a line: MapKit's own polyline renderer, wider, in the
/// border colour, never added to a map — only drawn from inside another
/// renderer's draw, under the line it outlines.
///
/// MapKit's stroke rather than a path stroked by hand, because MapKit thins a
/// line's points to what the zoom can show before stroking it and nothing
/// outside it can — see ``RouteBorder`` for what the hand-stroked outline
/// cost. Sized by the outer renderer's `contentScaleFactor`, which is how
/// MapKit widens the line on top; the copy is never on a map, so its own
/// factor stays one and the factor goes into its width and dashes instead.
nonisolated enum RouteBorderLine {
    /// - Parameters:
    ///   - lineWidth: the outlined line's width, in points.
    ///   - dashes: the outlined line's dashes, in points; empty for solid.
    ///   - scale: the outer renderer's `contentScaleFactor`.
    static func make(
        for polyline: MKPolyline,
        lineWidth: Double,
        dashes: [Double],
        cap: CGLineCap,
        color: CGColor?,
        scale: CGFloat
    ) -> MKPolylineRenderer {
        let line = MKPolylineRenderer(polyline: polyline)
        let border = RouteBorder.width(forLineWidth: lineWidth)
        let outlined = RouteBorder.dashes(outlining: dashes, cap: cap, borderWidth: border)
        line.lineWidth = CGFloat(lineWidth + border * 2) * scale
        line.lineJoin = .round
        line.lineCap = cap
        // swiftlint:disable:next legacy_objc_type
        line.lineDashPattern = outlined.lengths.isEmpty ? nil : outlined.lengths.map { NSNumber(value: $0 * scale) }
        line.lineDashPhase = CGFloat(outlined.phase) * scale
        #if canImport(UIKit)
        line.strokeColor = color.map { UIColor(cgColor: $0) }
        #else
        line.strokeColor = color.flatMap { NSColor(cgColor: $0) }
        #endif
        return line
    }
}
