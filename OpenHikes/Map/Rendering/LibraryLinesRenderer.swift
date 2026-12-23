//
//  LibraryLinesRenderer.swift
//  OpenHikes
//
//  Every line in the library, in one overlay with one renderer, because a
//  library can hold hundreds of hikes over the same ground. An overlay each
//  would be a transparency layer each in every tile, and faded lines laid on
//  one another add up until the line is solid.
//
//  So ``LibraryLinesOverlay`` covers the world, and one renderer draws into
//  each tile the lines that cross it: every outline first, then every line,
//  inside one transparency layer at ``layerAlpha``. The world and not the
//  lines' extent, so a hike added far away does not change the overlay, which
//  MapKit would have to drop and draw again.
//
//  The strokes are MapKit's own polyline renderers, never added to a map and
//  drawn from inside this one's draw, because MapKit thins a line's points to
//  what the zoom can show and nothing outside it can. Each measures from its
//  own polyline's corner, so the context is moved there first. They are built
//  at the first draw, for the `contentScaleFactor` MapKit gives this renderer
//  once it is on a map: see ``RouteBorderLine``.
//

import MapKit
import OpenHikesData
import os
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The one overlay the library's lines are drawn in.
nonisolated final class LibraryLinesOverlay: NSObject, MKOverlay, Sendable {
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world
}

nonisolated final class LibraryLinesRenderer: MKOverlayRenderer {
    struct Line {
        /// One polyline for each stretch walked between pauses.
        let polylines: [MKPolyline]
        let boundingMapRect: MKMapRect
        /// The hike's own color, opaque: the layer fades it.
        let color: CGColor
    }

    /// How strongly the layer is laid over the map. Not `MKOverlayRenderer`'s own
    /// `alpha`, which MapKit applies to every stroke as it is drawn, so an outline
    /// would show through the line over it.
    let layerAlpha: CGFloat
    /// Every line's width, in points, without its outline.
    let lineWidth: CGFloat
    /// The outline's color, opaque, or `nil` for none.
    var borderColor: CGColor? {
        state.withLockUnchecked { $0.borderColor }
    }

    private struct Strokes {
        let border: MKPolylineRenderer?
        let line: MKPolylineRenderer
    }

    private struct State {
        var lines: [Line] = []
        /// Each drawn polyline's strokes, and the scale they were built for.
        var strokes: [ObjectIdentifier: Strokes] = [:]
        var scale: CGFloat = 0
        /// Kept with the strokes it is drawn into, so one draw never mixes two colors.
        var borderColor: CGColor?
    }

    private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())

    init(overlay: LibraryLinesOverlay, layerAlpha: CGFloat, lineWidth: CGFloat, borderColor: CGColor?) {
        self.layerAlpha = layerAlpha
        self.lineWidth = lineWidth
        super.init(overlay: overlay)
        state.withLockUnchecked { $0.borderColor = borderColor }
    }

    /// Outlines every line in `color` from now on. The strokes are built again as
    /// they are drawn, because each carries its outline.
    func setBorderColor(_ color: CGColor?) {
        let changed = state.withLockUnchecked { state in
            guard state.borderColor != color else { return false }
            state.borderColor = color
            state.strokes = [:]
            return true
        }
        if changed { setNeedsDisplay() }
    }

    /// The lines to draw from now on, oldest first so the newest is drawn on top.
    /// The strokes of a polyline still drawn are kept.
    func setLines(_ lines: [Line]) {
        state.withLockUnchecked { state in
            let kept = Set(lines.flatMap { $0.polylines.map(ObjectIdentifier.init) })
            state.strokes = state.strokes.filter { kept.contains($0.key) }
            state.lines = lines
        }
        setNeedsDisplay()
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let scale = contentScaleFactor
        let reach = strokeReach(lineWidth: lineWidth, zoomScale: zoomScale)
        let crossing = state.withLockUnchecked { state in
            state.lines.filter { $0.boundingMapRect.insetBy(dx: -reach, dy: -reach).intersects(mapRect) }
        }
        guard !crossing.isEmpty else { return }
        let drawn = crossing.flatMap { line in
            line.polylines.map { ($0, line.color) }
        }
        let strokes = strokes(for: drawn, scale: scale)
        let covered = crossing.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
            .insetBy(dx: -reach, dy: -reach)
            .intersection(mapRect)
        guard !covered.isNull, !covered.isEmpty else { return }

        context.saveGState()
        // MapKit can leave a dash on the context, which a solid stroke would
        // otherwise inherit.
        context.setLineDash(phase: 0, lengths: [])
        context.setAlpha(layerAlpha)
        context.beginTransparencyLayer(in: rect(for: covered), auxiliaryInfo: nil)
        for (polyline, stroke) in zip(drawn.map(\.0), strokes) {
            guard let border = stroke.border else { continue }
            drawInPlace(of: polyline, context: context) {
                border.draw(mapRect, zoomScale: zoomScale, in: context)
            }
        }
        for (polyline, stroke) in zip(drawn.map(\.0), strokes) {
            drawInPlace(of: polyline, context: context) {
                stroke.line.draw(mapRect, zoomScale: zoomScale, in: context)
            }
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// The strokes for each of `drawn`, built the first time they are asked for.
    private func strokes(for drawn: [(MKPolyline, CGColor)], scale: CGFloat) -> [Strokes] {
        state.withLockUnchecked { state in
            if state.scale != scale {
                state.strokes = [:]
                state.scale = scale
            }
            return drawn.map { polyline, color in
                let key = ObjectIdentifier(polyline)
                if let built = state.strokes[key] { return built }
                let built = makeStrokes(for: polyline, color: color, border: state.borderColor, scale: scale)
                state.strokes[key] = built
                return built
            }
        }
    }

    private func makeStrokes(
        for polyline: MKPolyline,
        color: CGColor,
        border borderColor: CGColor?,
        scale: CGFloat
    ) -> Strokes {
        let line = MKPolylineRenderer(polyline: polyline)
        line.lineWidth = lineWidth * scale
        line.lineJoin = .round
        line.lineCap = .round
        #if canImport(UIKit)
        line.strokeColor = UIColor(cgColor: color)
        #else
        line.strokeColor = NSColor(cgColor: color)
        #endif
        let border = borderColor.map { color in
            RouteBorderLine.make(
                for: polyline,
                lineWidth: Double(lineWidth),
                dashes: [],
                cap: .round,
                color: color,
                scale: scale
            )
        }
        return Strokes(border: border, line: line)
    }
}
