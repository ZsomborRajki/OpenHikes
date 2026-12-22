//
//  ElevationGraph.swift
//  OpenHikes
//
//  What stands where a screen draws a trail's elevation graph: the hike's own
//  screen (``HikeDetailView``) and a walk's summary (``WalkSummaryCoverage``).
//
//  Three answers, because a profile that has not been built yet says nothing
//  about whether the trail has heights. Until it is there a screen keeps the
//  graph's room (``ElevationChartRoom``), and only a profile that was built
//  and has nothing to draw is said to have none.
//

import OpenHikesData

nonisolated enum ElevationGraph {
    /// Nothing to draw a graph from, and nothing coming: a trail with no
    /// heights, or a walk whose hike has gone.
    case absent
    /// The line is still being read or measured.
    case pending
    /// The trail's profile, and what of it a walk covered where the graph is
    /// a walk's — see ``ElevationChartView/coverage``.
    case profile(RouteProfile, ElevationChartCoverage?)

    /// - Parameter profile: The profile of the line on screen, or `nil` while
    ///   it is still to be built.
    init(_ profile: RouteProfile?, coverage: ElevationChartCoverage? = nil) {
        guard let profile else {
            self = .pending
            return
        }
        self = ElevationChartView.draws(profile) ? .profile(profile, coverage) : .absent
    }
}
