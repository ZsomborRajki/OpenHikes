//
//  DirectionalPolylineRenderer+Blend.swift
//  OpenHikes
//
//  The gradient drawn over each place two colored stretches meet: see
//  ``RouteShadeBlend``.
//

import CoreGraphics
import MapKit
import OpenHikesData

nonisolated extension DirectionalPolylineRenderer {
    /// Paints `piece` over the flat stretches beneath it, a span at a time, each
    /// clipped to the span stroked solid at the line's width.
    ///
    /// On a dashed or dotted line the gradient recolors the stretches' own dashes
    /// where they lie: `.sourceAtop` paints only where a dash already is, at that
    /// dash's alpha. Dashes of the piece's own would fall at another phase, over
    /// borders already drawn. The gradient is opaque there, because `.sourceAtop`
    /// at the line's own alpha mixes it with the flat color beneath.
    ///
    /// Round caps whatever the pattern's, because flat ends would leave a notch on
    /// the outside of every bend two spans meet at.
    func drawBlend(_ piece: RouteShadeBlend.Piece, zoomScale: MKZoomScale, context: CGContext) {
        let width = lineWidth * contentScaleFactor / zoomScale
        context.saveGState()
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.setLineDash(phase: 0, lengths: [])
        let gapped = !pattern.dashLengths(forWidth: Double(lineWidth)).isEmpty
        if !gapped {
            context.setLineWidth(width)
        } else {
            // A little wider than the line, so the dashes' anti-aliased edges are
            // recolored with them: see ``holeOverreach``.
            context.setLineWidth(width + Self.holeOverreach / zoomScale)
            context.setBlendMode(.sourceAtop)
        }
        for span in piece.spans {
            let path = CGMutablePath()
            path.addLines(between: piece.points[span.range].map(point(for:)))
            context.saveGState()
            context.addPath(path)
            context.replacePathWithStrokedPath()
            context.clip()
            context.drawLinearGradient(
                gapped ? piece.opaqueGradient : piece.gradient,
                start: point(for: span.gradientStart),
                end: point(for: span.gradientEnd),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
            context.restoreGState()
        }
        context.restoreGState()
    }
}
