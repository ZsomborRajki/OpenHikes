//
//  DirectionalPolylineRenderer+Pauses.swift
//  OpenHikes
//
//  The route line, cut where the walk was paused, because a paused leg is not
//  trail (``RouteBoundary``). The line is stroked walked run by walked run, and
//  the dotted overlay is all that crosses a pause.
//
//  Cut here and not into an overlay for each run, because the line is still
//  one route to everything else: the fit, the tap, the colored stretches, and
//  the chevrons, which ``RouteChevronField`` keeps off each other across a
//  pause too. Cut and not cleared, because clearing the paused leg would notch
//  any walked run that crosses it.
//
//  Runs can lie over each other, as an out-and-back's do, so each pass (every
//  border, then every clear, then every line) is put down as one stroke of the
//  whole line would put it.
//

import MapKit
import os
import UIKit

nonisolated extension DirectionalPolylineRenderer {
    struct RunState {
        var runs: [MKPolyline] = []
        var pausedLegs: Set<Int> = []
        var chevronPath: RouteChevrons.Path?
        /// Built by the first draw that needs them, and dropped by any change to how
        /// the line is stroked.
        var built: (scale: CGFloat, lines: [RunLine])?
    }

    struct RunLine {
        let polyline: MKPolyline
        let line: MKPolylineRenderer
        let border: MKPolylineRenderer?
    }

    /// The walked runs the line is stroked as. Empty when it has no pause, and
    /// when every leg of it was paused, which ``pausedLegs`` tells apart.
    var runs: [MKPolyline] {
        runState.withLockUnchecked { $0.runs }
    }

    /// The legs a pause opened, as ``TrailRuns/pausedLegs``. No line and no
    /// chevron is drawn along them.
    var pausedLegs: Set<Int> {
        runState.withLockUnchecked { $0.pausedLegs }
    }

    /// Whether the line was paused, and so is stroked run by run.
    var isCut: Bool {
        runState.withLockUnchecked { !$0.pausedLegs.isEmpty }
    }

    /// Cuts the line into `runs` across `pausedLegs` — or, with no paused
    /// legs, strokes it whole again.
    func setRuns(_ runs: [MKPolyline], pausedLegs: Set<Int>) {
        runState.withLockUnchecked { state in
            state.runs = pausedLegs.isEmpty ? [] : runs
            state.pausedLegs = pausedLegs
            state.built = nil
            state.chevronPath = nil
        }
    }

    /// Built once on the drawing thread. Only a change to the pauses changes
    /// the distances on this renderer's polyline.
    func chevronPath() -> RouteChevrons.Path {
        let line = polyline
        return runState.withLockUnchecked { state in
            if let path = state.chevronPath { return path }
            let path = RouteChevrons.Path(line: line, pausedLegs: state.pausedLegs)
            state.chevronPath = path
            return path
        }
    }

    /// The line's stroke: MapKit's own over the whole overlay, or the walked runs'
    /// copies when the line was paused.
    func strokeLine(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard isCut else {
            super.draw(mapRect, zoomScale: zoomScale, in: context)
            return
        }
        let reached = runLines(reaching: mapRect, zoomScale: zoomScale)
        let lineAlpha = strokeColor?.cgColor.alpha ?? 0
        composite(reached, alpha: lineAlpha, in: mapRect, zoomScale: zoomScale, context: context) { run in
            run.line.draw(mapRect, zoomScale: zoomScale, in: context)
        }
    }

    /// The border under the line, round every walked run, or `false` for a line
    /// with no pause, whose border is drawn whole.
    ///
    /// Every run's border goes down before any run's line is cleared out of it.
    /// Run by run, a later border would show inside an earlier run it crosses.
    func strokeRunBorders(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) -> Bool {
        guard isCut else { return false }
        let reached = runLines(reaching: mapRect, zoomScale: zoomScale)
        let borderAlpha = borderColor?.alpha ?? 0
        composite(reached, alpha: borderAlpha, in: mapRect, zoomScale: zoomScale, context: context) { run in
            run.border?.draw(mapRect, zoomScale: zoomScale, in: context)
        }
        guard (strokeColor?.cgColor.alpha ?? 0) < 1 else { return true }
        context.saveGState()
        context.setBlendMode(.clear)
        for run in reached {
            drawInPlace(of: run.polyline, context: context) {
                run.line.draw(mapRect, zoomScale: zoomScale, in: context)
            }
        }
        context.restoreGState()
        return true
    }

    /// One pass over `runs`, composited as one stroke of them all would be: where
    /// runs lie over each other, a translucent color is painted once.
    ///
    /// Each run replaces what the runs before it put down (`.copy`), inside a
    /// layer, so that it replaces nothing of the map's. Only for a translucent
    /// pass with two runs or more within reach, because the layer is a bitmap made
    /// on every draw.
    ///
    /// Not one `MKMultiPolylineRenderer` of every run, which composites the same
    /// way by itself: a 20,000-point walk in two runs, seen whole, took it 14.2 ms
    /// a tile against 1.3 ms for the copies.
    private func composite(
        _ runs: [RunLine],
        alpha: CGFloat,
        in mapRect: MKMapRect,
        zoomScale: MKZoomScale,
        context: CGContext,
        _ pass: (RunLine) -> Void
    ) {
        let layer = layerBounds(of: runs, alpha: alpha, in: mapRect, zoomScale: zoomScale)
        if let layer {
            context.beginTransparencyLayer(in: layer, auxiliaryInfo: nil)
            context.saveGState()
            context.setBlendMode(.copy)
        }
        for run in runs {
            drawInPlace(of: run.polyline, context: context) { pass(run) }
        }
        if layer != nil {
            context.restoreGState()
            context.endTransparencyLayer()
        }
    }

    /// Where ``composite(_:alpha:in:zoomScale:context:_:)`` puts a pass's
    /// layer, or `nil` where the pass needs none.
    private func layerBounds(
        of runs: [RunLine],
        alpha: CGFloat,
        in mapRect: MKMapRect,
        zoomScale: MKZoomScale
    ) -> CGRect? {
        guard runs.count > 1, alpha > 0, alpha < 1 else { return nil }
        let reach = strokeReach(lineWidth: lineWidth, zoomScale: zoomScale)
        let bounds = runs.reduce(MKMapRect.null) { $0.union($1.polyline.boundingMapRect) }
        return layerRect(over: bounds, reach: reach, in: mapRect)
    }

    /// The runs' copies whose strokes can reach into `mapRect`.
    private func runLines(reaching mapRect: MKMapRect, zoomScale: MKZoomScale) -> [RunLine] {
        let reach = strokeReach(lineWidth: lineWidth, zoomScale: zoomScale)
        let near = mapRect.insetBy(dx: -reach, dy: -reach)
        return runLines(forScale: contentScaleFactor).filter { $0.polyline.boundingMapRect.intersects(near) }
    }

    /// The runs' copies for a renderer at `scale`, and none for a line never cut.
    /// Scaled for the reason ``RouteBorderLine`` gives.
    private func runLines(forScale scale: CGFloat) -> [RunLine] {
        runState.withLockUnchecked { state in
            if let built = state.built, built.scale == scale { return built.lines }
            let bordered = (borderColor?.alpha ?? 0) > 0
            let lines = state.runs.map { run in
                let line = MKPolylineRenderer(polyline: run)
                line.strokeColor = strokeColor
                line.lineWidth = lineWidth * scale
                line.lineJoin = lineJoin
                line.lineCap = lineCap
                // swiftlint:disable:next legacy_objc_type
                line.lineDashPattern = lineDashPattern?.map { NSNumber(value: $0.doubleValue * Double(scale)) }
                line.lineDashPhase = lineDashPhase * scale
                return RunLine(
                    polyline: run,
                    line: line,
                    border: bordered ? makeBorderLine(for: run, scale: scale) : nil
                )
            }
            state.built = (scale, lines)
            return lines
        }
    }
}
