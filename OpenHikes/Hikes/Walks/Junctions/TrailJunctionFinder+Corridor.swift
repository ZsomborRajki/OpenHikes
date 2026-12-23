//
//  TrailJunctionFinder+Corridor.swift
//  OpenHikes
//
//  Which of the trail graph's regions a line's junctions are read from: those
//  its walked legs run through, one point a region
//  (`TrailGraphCorridor+Line.swift`).
//
//  A leg too long to be searched (``Network/searches(_:_:within:)``) names
//  nothing between its ends: no junction is looked for along it, and its
//  regions would spend the provider's requests on ground nobody walked. A GPX
//  file whose first point is at 0°, 0° would spend them all before the route
//  began.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated extension TrailJunctionFinder {
    /// One point in each region `profile`'s junctions are read from, as
    /// `provider` keys them.
    static func corridor(
        along profile: RouteProfile,
        for provider: any TrailGraphProviding
    ) -> [CLLocationCoordinate2D] {
        TrailGraphCorridor.coordinates(
            along: profile.coordinates,
            runs: profile.trailRuns,
            for: provider
        ) { start, end in
            Network.searches(start, end, within: nodeReachMeters)
        }
    }
}
