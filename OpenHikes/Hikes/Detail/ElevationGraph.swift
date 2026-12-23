//
//  ElevationGraph.swift
//  OpenHikes
//
//  What stands where a screen draws a trail's elevation graph. A profile still
//  to be built says nothing about whether the trail has heights, so until then
//  a screen keeps the graph's room (``ElevationChartRoom``).
//

import OpenHikesData

nonisolated enum ElevationGraph {
    /// Nothing to draw a graph from, and nothing coming: a trail with no
    /// heights, or a walk whose hike has gone.
    case absent
    /// The line is still being read or measured.
    case pending
    /// The trail's profile, and for a walk what of it was covered: see
    /// ``ElevationChartView/coverage``.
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
