//
//  MapRouteTrim+KeptLine.swift
//  OpenHikes
//
//  The kept line *Edit Route* draws itself, where the hike's own line on the
//  map is not the kept one: see `MapRouteTrim.swift`.
//
//  - **Cut at its pauses** into the pieces ``TrailRuns`` cuts every surface's
//    line into. One stroke of the whole line would draw a drive Auto-Pause
//    stopped for as trail. A paused leg is drawn in the pause's own style
//    (`applyPausedStyle(to:)`).
//  - **Each piece stroked between the cuts.** A cut is a fraction of the whole
//    line as MapKit measures it (``RouteTrimLine/drawnFractions``), read across
//    the span the piece takes up. Both are in map points, so a drag changes
//    only the pieces the cuts stand on.
//

import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One piece of the kept line: a walked run, or a paused leg between two.
struct RouteTrimKeptPiece {
    let polyline: MKPolyline
    let isPaused: Bool
    /// Where the piece begins and ends along the whole line, 0 to 1.
    let span: ClosedRange<Double>
    /// Set when MapKit asks for it, after the overlay is added.
    weak var renderer: MKPolylineRenderer?

    /// How far along the piece the spot `fraction` of the whole line is, 0 to
    /// 1, held to its two ends.
    func fraction(of fraction: Double) -> Double {
        let length = span.upperBound - span.lowerBound
        guard length > 0 else { return fraction > span.lowerBound ? 1 : 0 }
        return ((fraction - span.lowerBound) / length).clamped(to: 0...1)
    }
}

extension MapView.Coordinator {
    /// The kept line of `line`, cut at its pauses.
    static func keptPieces(of line: RouteTrimLine) -> [RouteTrimKeptPiece] {
        let runs = line.route.trailRuns
        let walked = runs.walkedRuns.map { run in
            keptPiece(of: line, points: run.lowerBound...(run.upperBound - 1), isPaused: false)
        }
        let paused = runs.pausedLegs.map { leg in keptPiece(of: line, points: leg...(leg + 1), isPaused: true) }
        return walked + paused
    }

    private static func keptPiece(
        of line: RouteTrimLine,
        points: ClosedRange<Int>,
        isPaused: Bool
    ) -> RouteTrimKeptPiece {
        let coordinates = Array(line.profile.coordinates[points])
        return RouteTrimKeptPiece(
            polyline: MKPolyline(coordinates: coordinates, count: coordinates.count),
            isPaused: isPaused,
            span: line.drawnFractions[points.lowerBound]...line.drawnFractions[points.upperBound]
        )
    }

    /// Strokes the part of `piece` between the two cuts.
    func coverKept(
        _ piece: RouteTrimKeptPiece,
        with renderer: MKPolylineRenderer,
        from start: RouteTrimLine.Spot,
        to end: RouteTrimLine.Spot
    ) {
        cover(renderer, from: piece.fraction(of: start.drawnFraction), to: piece.fraction(of: end.drawnFraction))
    }

    /// The renderer for a piece of the kept line, or `nil` for any other
    /// polyline.
    func routeTrimKeptRenderer(for polyline: MKPolyline) -> MKPolylineRenderer? {
        guard let index = routeTrimMap.keptPieces.firstIndex(where: { $0.polyline === polyline }) else { return nil }
        let piece = routeTrimMap.keptPieces[index]
        let renderer = MKPolylineRenderer(polyline: polyline)
        if piece.isPaused {
            applyPausedStyle(to: renderer)
        } else {
            #if os(macOS)
            renderer.strokeColor = NSColor(drawnStyle.tint).withAlphaComponent(1)
            #else
            renderer.strokeColor = UIColor(drawnStyle.tint).withAlphaComponent(1)
            #endif
            renderer.lineWidth = CGFloat(drawnStyle.width)
            renderer.lineJoin = .round
            renderer.lineCap = .round
        }
        routeTrimMap.keptPieces[index].renderer = renderer
        // Here too: MapKit asks for the renderer after the pass that added the
        // overlay and could not set its cuts.
        if let session = routeTrimMap.session,
           let start = session.keptSpot(of: .start), let end = session.keptSpot(of: .end) {
            coverKept(piece, with: renderer, from: start, to: end)
        }
        return renderer
    }
}
