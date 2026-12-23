//
//  WatchTrailPackage+Budget.swift
//  OpenHikesShared
//
//  Which of a route's points cross to the watch, and which of its pauses cross
//  with them.
//
//  The watch can refuse a paused leg only if the leg is the pause alone, so the
//  phone keeps both ends of every pause it sends. A GPX file opens a pause at
//  every `<trkseg>`, and nothing bounds those: 2,000 segments would send 4,648
//  points and draw about 6,000 polylines. So at most
//  ``WatchTrailPackage/pauseBudget`` pauses cross, and their ends come out of
//  ``WatchTrailPackage/pointBudget``, never on top of it.
//
//  The longest breaks are kept. A break of a kilometer is a drive or a lift,
//  which a hiker must not follow; one of a few meters is a dropout on ground
//  most likely walked, and folding it into the line is the smaller error.
//

import Foundation

public extension WatchTrailPackage {
    /// How many of a route's pauses cross to the watch. Fifty cost at most a
    /// hundred of the ``pointBudget``'s points, and at most 152 polylines on
    /// the watch's map.
    static let pauseBudget = 50

    /// The points of a route that cross, and which of them a recording resumed
    /// on.
    struct KeptPoints: Sendable, Equatable {
        /// Indices into the route, ascending.
        public var routeIndices: [Int]
        /// Indices into ``routeIndices`` of the points a kept pause resumed on:
        /// what ``WatchTrailPackage/pauseIndices`` carries. The point before
        /// each is the route point before it.
        public var pauseIndices: [Int]
    }

    /// Which points of a route cross, given the route cut at its pauses. A
    /// route that fits crosses whole, and a longer one as exactly
    /// ``pointBudget`` points, its first and last among them.
    ///
    /// The kept pauses are those with the longest gaps, ties going to the
    /// earlier one so that the same route always packages the same way.
    ///
    /// - Parameters:
    ///   - runs: the route cut at its pauses.
    ///   - gapMeters: the length of the break across paused leg `leg`, on the
    ///     ground. Asked only when there are more pauses than cross.
    static func keptPoints(
        of runs: TrailRuns,
        gapMeters: (_ leg: Int) -> Double,
        pointBudget: Int = Self.pointBudget,
        pauseBudget: Int = Self.pauseBudget
    ) -> KeptPoints {
        // A pause costs at most two points, and the stride needs two of its own
        // for the ends of the line.
        let affordable = max(0, min(pauseBudget, (pointBudget - 2) / 2))
        let keptLegs: [Int]
        if runs.pausedLegs.count <= affordable {
            keptLegs = runs.pausedLegs
        } else {
            // A non-finite gap would make the order below inconsistent.
            let gaps = runs.pausedLegs.map { leg in
                let gap = gapMeters(leg)
                return gap.isFinite ? gap : 0
            }
            keptLegs = runs.pausedLegs.indices
                .sorted { gaps[$0] != gaps[$1] ? gaps[$0] > gaps[$1] : $0 < $1 }
                .prefix(affordable)
                .map { runs.pausedLegs[$0] }
        }
        let ends = Set(keptLegs.flatMap { [$0, $0 + 1] })
        let resumes = Set(keptLegs.map { $0 + 1 })
        // The stride never lands on an end, or it would lose a point to every
        // end it happened to keep. The ends leave it two points at least
        // (`affordable` above), so only a budget below two is raised.
        let routeIndices = decimatedIndices(count: runs.pointCount, maxPoints: max(2, pointBudget), keeping: ends)
        let pauseIndices = routeIndices.indices.filter { resumes.contains(routeIndices[$0]) }
        return KeptPoints(routeIndices: routeIndices, pauseIndices: pauseIndices)
    }
}
