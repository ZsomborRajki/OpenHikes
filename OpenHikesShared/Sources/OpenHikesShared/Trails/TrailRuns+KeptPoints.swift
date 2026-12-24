//
//  TrailRuns+KeptPoints.swift
//  OpenHikesShared
//
//  Which of a line's pauses, and which of its points, a thinned copy of it
//  keeps.
//
//  A copy can tell a pause from trail only if the leg is the pause alone, so
//  it keeps both ends of every pause it names. A GPX file opens a pause at
//  every `<trkseg>`, and nothing bounds those: with all of them kept, 2,000
//  segments would send the watch 4,648 points and have it draw about 6,000
//  polylines. So each copy has a budget of pauses, whose ends come out of its
//  budget of points, never on top of it.
//
//  The longest breaks are kept. A break of a kilometer is a drive or a lift,
//  which a hiker must not follow; one of a few meters is a dropout on ground
//  most likely walked, and folding it into the line is the smaller error.
//

public extension TrailRuns {
    /// The `budget` paused legs with the longest gaps, in the line's order.
    /// Equal gaps go to the earlier leg, so that the same line is always cut
    /// the same way.
    ///
    /// - Parameter gapMeters: the length of the break across paused leg `leg`,
    ///   on the ground. Asked only when there are more pauses than `budget`.
    func longestPausedLegs(_ budget: Int, gapMeters: (_ leg: Int) -> Double) -> [Int] {
        guard pausedLegs.count > budget else { return pausedLegs }
        let ranked = pausedLegs.map { leg in
            let gap = gapMeters(leg)
            // A non-finite gap would make the order below inconsistent.
            return (leg: leg, gap: gap.isFinite ? gap : 0)
        }
        return ranked
            .sorted { $0.gap != $1.gap ? $0.gap > $1.gap : $0.leg < $1.leg }
            .prefix(max(0, budget))
            .map(\.leg)
            .sorted()
    }

    /// The points of a line a thinned copy keeps, and which of them a kept
    /// pause arrives at.
    struct KeptPoints: Sendable, Equatable {
        /// Indices into the line, ascending.
        public var routeIndices: [Int]
        /// Indices into ``routeIndices`` of the points a kept pause resumed on.
        /// The point before each is the line's point before it.
        public var pauseIndices: [Int]
    }

    /// Which points a copy of at most `pointBudget` points keeps: both ends of
    /// the `pauseBudget` longest pauses, and a stride over the rest. A line that
    /// fits is kept whole, and a longer one as exactly `pointBudget` points, its
    /// first and last among them.
    ///
    /// - Parameter gapMeters: as for ``longestPausedLegs(_:gapMeters:)``.
    func keptPoints(pointBudget: Int, pauseBudget: Int, gapMeters: (_ leg: Int) -> Double) -> KeptPoints {
        // A pause costs at most two points, and the stride needs two of its own
        // for the ends of the line.
        let legs = longestPausedLegs(min(pauseBudget, (pointBudget - 2) / 2), gapMeters: gapMeters)
        let resumes = Set(legs.map { $0 + 1 })
        // The ends leave the stride two points at least, so only a budget below
        // two is raised.
        let routeIndices = decimatedIndices(
            count: pointCount,
            maxPoints: max(2, pointBudget),
            keeping: resumes.union(legs)
        )
        let pauseIndices = routeIndices.indices.filter { resumes.contains(routeIndices[$0]) }
        return KeptPoints(routeIndices: routeIndices, pauseIndices: pauseIndices)
    }
}
