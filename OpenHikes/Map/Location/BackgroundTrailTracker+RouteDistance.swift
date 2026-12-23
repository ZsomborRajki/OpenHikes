//
//  BackgroundTrailTracker+RouteDistance.swift
//  OpenHikes
//
//  Telling the walk how far off the line a fix fell.
//

import Foundation

extension BackgroundTrailTracker {
    /// Called by both feeds for every fix, on the route as well: being back on
    /// it is what re-arms the off-trail reminder. `nil` is a fix that could not
    /// be matched, which is no evidence either way: see ``OffTrailWatch``.
    func reportRouteDistance(
        hikeID: UUID,
        offRouteMeters: Double?,
        at date: Date
    ) {
        walkSession?.recordRouteDistance(
            hikeID: hikeID,
            offRouteMeters: offRouteMeters,
            at: date
        )
    }
}
