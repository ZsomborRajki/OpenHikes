//
//  HikeLineSketch.swift
//  OpenHikes
//
//  A hike's line as its row draws it: the shape of the walk, small, in white
//  on the hike's colour. A shared hike's row draws its line the same way, so
//  the two lists read as one — see ``TrailLineTile``.
//
//  The row used to lead with a hiking figure in a circle, the same figure on
//  every row, so the only thing the mark said about a hike was its colour.
//  The line is the one drawing a hike has that no other hike has. The
//  library reads it for the map anyway, off the main actor, and fits it into
//  a unit square in the same read, once, so a row draws it at any size
//  without projecting it again and a list decodes no route.
//
//  The fit is ``WalkShareRouteShape``'s, the one the share card draws a trail
//  with: equirectangular around the line's middle latitude, the longer side
//  spanning the square, the line centred on the shorter. Nothing has to line
//  up with it, as nothing does there. And the pauses stay cut: a paused leg
//  is not trail (*The app* in AGENTS.md), so a walk taken in two pieces is
//  two lines in the row.
//
//  ## Every pause, not the map's
//
//  The map's outline (``LibraryLineOutline``) keeps only the
//  ``LibraryLineOutline/pauseBudget`` longest pauses and joins the line
//  across the rest, so that a file of a thousand `<trkseg>`s still fits its
//  point budget. A row would draw those joins as trail: a file walked in
//  pieces at two places drew a line between them. So a row's line is fitted
//  from the hike's whole route (``init(route:)``), every pause cut, and the
//  row's own budget is what it can show: a gap narrower than ``tolerance`` is
//  under the line's round ends anyway, so it is drawn closed, and one a row
//  can see stays open.
//
//  ## Simpler than the map's
//
//  A row draws the line in a square a few lines across, and every wiggle
//  narrower than the line it is drawn with thickens that line into beads. So
//  the fitted runs are thinned (``simplified(_:tolerance:)``) to the points
//  that stand further from the line through their neighbours than a row can
//  show. A switchback wider than the line survives, and a path's weave under
//  the trees does not.
//

import CoreGraphics
import CoreLocation
import OpenHikesData
import OpenHikesShared

nonisolated struct HikeLineSketch: Equatable, Sendable {
    /// The line in a unit square, y growing southwards as a screen's does:
    /// one run of two points or more per walked piece, in order.
    let runs: [[CGPoint]]

    /// How far a point may stand from the line that replaces it, in sides of
    /// the square: a quarter of the line a row draws it with, which is a
    /// twelfth of the square across.
    static let tolerance: CGFloat = 0.02

    /// Where the walk began, which the row marks with a dot.
    var start: CGPoint? { runs.first?.first }

    /// Fits a line's walked runs into one unit square.
    ///
    /// - Parameter outline: The line cut at its pauses, one run a walked
    ///   piece. A run of fewer than two points is no line, and is left out
    ///   of the drawing and of the fit.
    init(outline: [[CLLocationCoordinate2D]]) {
        let lines = outline.filter { $0.count > 1 }
        let points = Array(lines.joined())
        // The point each run after the first begins on is the point its
        // pause arrived at, which is what a pause is named by: see
        // ``TrailRuns``.
        var pauses: [Int] = []
        var count = 0
        for line in lines.dropLast() {
            count += line.count
            pauses.append(count)
        }
        let cut = TrailRuns(pointCount: points.count, pauseIndices: pauses)
        let fitted = WalkShareRouteShape(fitting: points, walked: [], cutAt: cut).trail
        runs = Self.closingUnseenGaps(fitted).map { Self.simplified($0) }
    }

    /// Fits a stored line: a hike's own as the library reads it, or a
    /// shared hike's.
    ///
    /// Cut at every one of its pauses, never at only the map's
    /// (``LibraryLineOutline/pauseBudget``), so a gap the map closes to keep
    /// its budget stays open in the row: see *Every pause, not the map's* in
    /// the file header. A point that is not a place on the earth is left out
    /// of its run.
    init(route: [RouteCoordinate]) {
        self.init(outline: route.trailRuns.walkedRuns.map { range in
            route[range].map(\.clCoordinate).filter(CLLocationCoordinate2DIsValid)
        })
    }

    /// `runs` with each gap narrower than ``tolerance`` closed: the run
    /// after it joined onto the one before.
    ///
    /// Drawn with round ends a few times wider than that, such a gap is
    /// covered either way. Closing it is what keeps a file cut into a
    /// thousand pieces end to end a few lines in a row, not a thousand.
    static func closingUnseenGaps(_ runs: [[CGPoint]]) -> [[CGPoint]] {
        var closed: [[CGPoint]] = []
        closed.reserveCapacity(runs.count)
        for run in runs {
            if let end = closed.last?.last, let resumed = run.first,
               hypot(resumed.x - end.x, resumed.y - end.y) < tolerance {
                closed[closed.count - 1].append(contentsOf: run.dropFirst(resumed == end ? 1 : 0))
            } else {
                closed.append(run)
            }
        }
        return closed
    }

    /// `points` without those that stand within `tolerance` of the line that
    /// replaces them, both ends kept: Ramer–Douglas–Peucker.
    ///
    /// Measured against the segment between two kept points, not the line
    /// through them, for the reason ``CommunityRouteOutline`` gives: a walk
    /// there and back turns round on the line through its two ends, and a
    /// loop's two ends are one point with no line through it at all.
    static func simplified(_ points: [CGPoint], tolerance: CGFloat = Self.tolerance) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var isKept = [Bool](repeating: false, count: points.count)
        isKept[0] = true
        isKept[points.count - 1] = true
        var spans = [(first: 0, last: points.count - 1)]
        while let span = spans.popLast() {
            var farthest = span.first
            var largest: CGFloat = 0
            for index in points.indices[span.first...span.last].dropFirst().dropLast() {
                let distance = Self.distance(of: points[index], from: points[span.first], to: points[span.last])
                if distance > largest {
                    largest = distance
                    farthest = index
                }
            }
            guard largest > tolerance else { continue }
            isKept[farthest] = true
            spans.append((first: span.first, last: farthest))
            spans.append((first: farthest, last: span.last))
        }
        return zip(points, isKept).compactMap { point, kept in kept ? point : nil }
    }

    /// How far `point` is from the segment between `start` and `end`: from
    /// the nearest point on it, clamped to its ends.
    private static func distance(of point: CGPoint, from start: CGPoint, to end: CGPoint) -> CGFloat {
        let across = end.x - start.x
        let down = end.y - start.y
        let lengthSquared = across * across + down * down
        let projection = (point.x - start.x) * across + (point.y - start.y) * down
        let along = lengthSquared > 0 ? min(max(projection / lengthSquared, 0), 1) : 0
        return hypot(point.x - (start.x + along * across), point.y - (start.y + along * down))
    }

    /// The runs laid into `rect`, the unit square scaled to fit its shorter
    /// side and centred on its longer one.
    func path(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        for run in runs {
            path.addLines(between: run.map { place($0, in: rect) })
        }
        return path
    }

    /// Where a point of the unit square falls in `rect`.
    func place(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        let side = min(rect.width, rect.height)
        return CGPoint(
            x: rect.midX + (point.x - 0.5) * side,
            y: rect.midY + (point.y - 0.5) * side
        )
    }
}
