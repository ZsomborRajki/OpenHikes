//
//  BorderedPolylineRenderer.swift
//  OpenHikes
//
//  A plain line with an outline: the trail being drawn in the maker, the red
//  line of a recording, and the shared hikes' lines. They sit on the maps a
//  hike's line does, and the map decides the outline's color: see
//  `MapCoordinator+LineOutlines.swift`.
//
//  Drawn as ``DirectionalPolylineRenderer`` draws a hike's border, from the
//  same ``RouteBorderLine``. Not that renderer itself, because its dashes come
//  from a ``RouteLinePattern``, and these lines dash by what their state means.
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
    /// The outline's color, or `nil`, or a clear color, for none.
    ///
    /// Held under one lock with the copy built from it, because it changes on
    /// the main thread while MapKit draws on its own. A draw reads the two
    /// together, so it cannot put a copy in the old color back after a change.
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

    /// The outline's color, and the border's copy of the line in it.
    private struct Outline {
        var color: CGColor?
        /// Built by the first draw that needs it and never changed afterwards, as
        /// ``DirectionalPolylineRenderer``'s own copy is.
        var line: (scale: CGFloat, line: MKPolylineRenderer)?
    }

    private let outline = OSAllocatedUnfairLock<Outline>(uncheckedState: Outline())

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        // One read of the outline for the whole draw.
        let border = borderLine(forScale: contentScaleFactor)
        let isolation = border == nil ? nil : isolationBounds(in: mapRect, zoomScale: zoomScale)
        if let isolation { context.beginTransparencyLayer(in: isolation, auxiliaryInfo: nil) }
        if let border {
            context.saveGState()
            // MapKit can leave a dash on the context, which a solid copy would
            // inherit.
            context.setLineDash(phase: 0, lengths: [])
            border.draw(mapRect, zoomScale: zoomScale, in: context)
            // Clears what the line covers, and leaves a ring.
            context.setBlendMode(.clear)
            super.draw(mapRect, zoomScale: zoomScale, in: context)
            context.restoreGState()
        }
        super.draw(mapRect, zoomScale: zoomScale, in: context)
        if isolation != nil { context.endTransparencyLayer() }
    }

    /// Where to draw the line and its border into a transparency layer, or `nil`
    /// under an opaque line, which paints back what the clear took. A translucent
    /// one would be laid over the empty grid, white, instead of over the map: see
    /// ``DirectionalPolylineRenderer``'s own `isolationBounds`.
    private func isolationBounds(in mapRect: MKMapRect, zoomScale: MKZoomScale) -> CGRect? {
        guard (strokeColor?.cgColor.alpha ?? 0) < 1 else { return nil }
        let reach = strokeReach(lineWidth: lineWidth, zoomScale: zoomScale)
        let bounds = overlay.boundingMapRect.insetBy(dx: -reach, dy: -reach).intersection(mapRect)
        guard !bounds.isNull, !bounds.isEmpty else { return nil }
        return rect(for: bounds)
    }

    private func invalidateBorderLine() {
        outline.withLockUnchecked { $0.line = nil }
    }

    /// The border's copy of the line at `scale`, or `nil` for no outline. Built
    /// under the lock the color is held under.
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
/// border color, never added to a map and only drawn from inside another
/// renderer's draw, under the line it outlines.
///
/// MapKit's stroke, because it thins a line's points to what the zoom can show
/// and nothing outside it can: a route seen whole, stroked by hand, cost tens
/// of milliseconds a tile.
///
/// MapKit widens a line on a map by its renderer's `contentScaleFactor`, the
/// screen's scale. The copy is never on a map and its own factor stays one, so
/// the factor goes into its width and dashes, or the border comes out a third
/// as wide as the line and hidden under it. Not into the zoom scale: that
/// thins the points, and would cut corners the line keeps. A renderer drawn in
/// a test has a factor of one, so no unit test sees any of this.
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
