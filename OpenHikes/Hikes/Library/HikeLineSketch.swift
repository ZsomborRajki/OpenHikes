//
//  HikeLineSketch.swift
//  OpenHikes
//
//  A hike's line as a row draws it: the shape of the walk, small, on a tile of
//  its color (``TrailLineTile``). It is fitted into a unit square once, off the
//  main actor, by ``WalkShareRouteShape``, the share card's fit, so a row draws
//  it at any size without projecting it again.
//
//  - **Every pause is cut, not the map's.** ``LibraryLineOutline`` joins the
//    line across the pauses past its budget, and a row would draw those joins
//    as trail. So a row's line is fitted from the hike's whole route, and
//    closes only the gaps too narrow to see.
//  - **It is simpler than the map's.** A wiggle narrower than the line it is
//    drawn with thickens that line into beads, so the points within
//    ``tolerance`` of the line that replaces them go. A switchback wider than
//    the line survives, and a path's weave under the trees does not.
//

import CoreGraphics
import CoreLocation
import OpenHikesData
import OpenHikesShared

nonisolated struct HikeLineSketch: Equatable, Sendable {
    /// In a unit square, y growing southwards as a screen's does: one run of
    /// two points or more per walked piece, in order.
    let runs: [[CGPoint]]

    /// How far a point may stand from the line that replaces it, in sides of
    /// the square: a quarter of the width a row draws the line in.
    static let tolerance: CGFloat = 0.02

    /// Where the walk began, which the row marks with a dot.
    var start: CGPoint? { runs.first?.first }

    /// Fits `outline`, a line cut at its pauses. A run of fewer than two points
    /// is no line, and is left out of the fit as well.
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

    /// Fits a stored line, cut at every one of its pauses. A point that is not
    /// a place on the earth is left out.
    init(route: [RouteCoordinate]) {
        self.init(outline: route.trailRuns.walkedRuns.map { range in
            route[range].map(\.clCoordinate).filter(CLLocationCoordinate2DIsValid)
        })
    }

    /// `runs` with each gap narrower than ``tolerance`` closed, which the
    /// line's round ends cover either way. A file cut into a thousand pieces
    /// end to end is then a few lines, not a thousand.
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

    static func simplified(_ points: [CGPoint], tolerance: CGFloat = Self.tolerance) -> [CGPoint] {
        LineThinning.thinned(points, tolerance: tolerance) { distance(of: $0, from: $1, to: $2) }
    }

    /// From the nearest point on the segment, clamped to its ends
    /// (``LineThinning``).
    private static func distance(of point: CGPoint, from start: CGPoint, to end: CGPoint) -> CGFloat {
        let across = end.x - start.x
        let down = end.y - start.y
        let lengthSquared = across * across + down * down
        let projection = (point.x - start.x) * across + (point.y - start.y) * down
        let along = lengthSquared > 0 ? min(max(projection / lengthSquared, 0), 1) : 0
        return hypot(point.x - (start.x + along * across), point.y - (start.y + along * down))
    }

    /// The runs laid into `rect`: the square scaled to its shorter side and
    /// centered on its longer one.
    func path(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        for run in runs {
            path.addLines(between: run.map { place($0, in: rect) })
        }
        return path
    }

    func place(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        let side = min(rect.width, rect.height)
        return CGPoint(
            x: rect.midX + (point.x - 0.5) * side,
            y: rect.midY + (point.y - 0.5) * side
        )
    }
}
