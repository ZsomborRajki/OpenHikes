//
//  RouteShadeBlend.swift
//  OpenHikes
//
//  Where one colored stretch of the line meets the next, the color slides from
//  one into the other rather than changing at a hard edge.
//
//  Each stretch is still drawn flat, and a *piece* of line with a gradient is
//  drawn over every place two of them meet. Only the pieces are gradients:
//  MapKit's own gradient renderer draws the whole line as one, and took
//  fourteen times as long per tile on a 2,000-point route.
//
//  A piece reaches the same distance into both stretches, so the colors are
//  half and half where they meet. The distance is a share of the shorter
//  stretch, not a fixed one, which would be shorter than the line is wide on a
//  route seen whole, too short to draw.
//
//  A piece that long bends, and a linear gradient colors a point by how far it
//  lies along one straight line, not along the route. Through a hairpin that
//  puts the half-and-half mix far from the shared point. So a piece is painted
//  in ``Span``s: cut at the shared point, and wherever else a straight gradient
//  would stray by more than ``spanTolerance``.

import Algorithms
import CoreGraphics
import MapKit

nonisolated enum RouteShadeBlend {
    /// How far into each of its two stretches a blend reaches, as a share of the
    /// shorter one. A quarter, so every stretch keeps its middle half in its own
    /// color.
    static let reachShare = 0.25

    /// How far from its place in the fade a span's straight gradient may color a
    /// point, as a share of the whole fade: too little to see, and enough to keep
    /// a piece through switchbacks to a few gradients.
    static let spanTolerance = 1.0 / 16

    struct Piece {
        let points: [MKMapPoint]
        let bounds: MKMapRect
        let spans: [Span]
        let gradient: CGGradient
        /// ``gradient`` at full alpha, for a dashed or dotted line: see
        /// ``DirectionalPolylineRenderer/drawBlend(_:zoomScale:context:)``.
        let opaqueGradient: CGGradient
    }

    /// A part of a piece that one straight gradient can colour.
    struct Span {
        /// The span's points, as indices into the piece's.
        let range: ClosedRange<Int>
        /// Where the piece's gradient starts and ends for this span, on the line
        /// through its first and last points, so that each of the two takes the color
        /// of its place in the fade.
        let gradientStart: MKMapPoint
        let gradientEnd: MKMapPoint
    }

    /// One entry per pair of neighboring `shades`: the piece between them, or
    /// `nil` where they do not meet, share a color, or have no length to fade over.
    ///
    /// Positional, because a piece is drawn straight after the stretch it blends
    /// into and before the next. Painted last, a blend on the way out would show
    /// on top of an out-and-back trail's way back.
    static func pieces(between shades: [DirectionalPolylineRenderer.Shade]) -> [Piece?] {
        shades.adjacentPairs().map { previous, next in
            piece(from: previous, to: next)
        }
    }

    private static func piece(
        from previous: DirectionalPolylineRenderer.Shade,
        to next: DirectionalPolylineRenderer.Shade
    ) -> Piece? {
        let before = previous.polyline.mapPoints
        let after = next.polyline.mapPoints
        guard let end = before.last, let start = after.first, end.x == start.x, end.y == start.y,
              previous.color != next.color,
              let gradient = linearGradient(from: previous.color, to: next.color),
              let opaqueGradient = linearGradient(
                  from: previous.color.copy(alpha: 1) ?? previous.color,
                  to: next.color.copy(alpha: 1) ?? next.color
              )
        else { return nil }
        let reach = reachShare * min(length(of: before), length(of: after))
        let tail = leading(before.reversed(), reach: reach)
        let head = leading(after, reach: reach)
        let line = Array(tail.reversed() + head.dropFirst())
        let spans = spans(of: line, meeting: tail.count - 1)
        guard !spans.isEmpty else { return nil }
        let bounds = MKPolyline(points: line, count: line.count).boundingMapRect
        return Piece(points: line, bounds: bounds, spans: spans, gradient: gradient, opaqueGradient: opaqueGradient)
    }

    /// `line` in spans, cut at `meeting`, the point the stretches share. None for
    /// a line with no length.
    private static func spans(of line: [MKMapPoint], meeting: Int) -> [Span] {
        let along = line.adjacentPairs().reductions(0) { total, pair in total + distance(pair.0, pair.1) }
        guard let length = along.last, length > 0 else { return [] }
        let fade = along.map { $0 / length }
        return spans(of: line, fade: fade, in: 0...meeting)
            + spans(of: line, fade: fade, in: meeting...(line.count - 1))
    }

    /// `line[range]` as one span if a straight gradient colors every point close
    /// enough to its place in the fade, or else cut where it strays furthest and
    /// each side tried again.
    private static func spans(of line: [MKMapPoint], fade: [Double], in range: ClosedRange<Int>) -> [Span] {
        let start = line[range.lowerBound], end = line[range.upperBound]
        let from = fade[range.lowerBound], share = fade[range.upperBound] - from
        guard share > 0 else { return [] }
        let chord = (x: end.x - start.x, y: end.y - start.y)
        let squared = chord.x * chord.x + chord.y * chord.y
        var worst: (index: Int, error: Double)?
        for index in range.dropFirst().dropLast() {
            let error: Double
            if squared > 0 {
                let point = line[index]
                let across = ((point.x - start.x) * chord.x + (point.y - start.y) * chord.y) / squared
                error = abs(from + share * across - fade[index])
            } else {
                // A span that comes back to where it started has no direction for a
                // gradient to take, so it is always cut.
                error = .infinity
            }
            if error > (worst?.error ?? spanTolerance) { worst = (index, error) }
        }
        guard let worst else {
            // The gradient runs through the whole fade, so its ends lie out beyond
            // a span that covers only `share` of it.
            let onChord = { (fraction: Double) in
                MKMapPoint(x: start.x + chord.x * fraction, y: start.y + chord.y * fraction)
            }
            let span = Span(
                range: range,
                gradientStart: onChord(-from / share),
                gradientEnd: onChord((1 - from) / share)
            )
            return [span]
        }
        return spans(of: line, fade: fade, in: range.lowerBound...worst.index)
            + spans(of: line, fade: fade, in: worst.index...range.upperBound)
    }

    private static func linearGradient(from start: CGColor, to end: CGColor) -> CGGradient? {
        CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [start, end] as CFArray,
            locations: [0, 1]
        )
    }

    private static func length(of points: [MKMapPoint]) -> Double {
        points.adjacentPairs().reduce(0) { total, pair in total + distance(pair.0, pair.1) }
    }

    private static func distance(_ from: MKMapPoint, _ to: MKMapPoint) -> Double {
        hypot(to.x - from.x, to.y - from.y)
    }

    /// The first `reach` map points of the line through `points`, ending on
    /// a point placed exactly that far along it.
    private static func leading<Points: Collection<MKMapPoint>>(_ points: Points, reach: Double) -> [MKMapPoint] {
        var kept: [MKMapPoint] = []
        var left = reach
        for point in points {
            guard let last = kept.last else {
                kept.append(point)
                continue
            }
            let step = distance(last, point)
            if step >= left {
                let along = step > 0 ? left / step : 0
                kept.append(MKMapPoint(x: last.x + (point.x - last.x) * along, y: last.y + (point.y - last.y) * along))
                return kept
            }
            left -= step
            kept.append(point)
        }
        return kept
    }
}
