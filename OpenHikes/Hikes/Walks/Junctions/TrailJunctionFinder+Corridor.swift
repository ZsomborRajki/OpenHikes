//
//  TrailJunctionFinder+Corridor.swift
//  OpenHikes
//
//  Which of the trail graph's regions a line's junctions are read from:
//  those its walked legs run through, not only those its points are in, so
//  a fork between two points of a sparse GPX file is said. One point a
//  region, in line order, and capped by the provider alone — see
//  `TrailGraphCorridor+Line.swift`.
//
//  ## Only the legs the finder searches
//
//  A leg too long to be searched (``Network/searches(_:_:within:)``) names
//  nothing between its ends, because no junction is looked for along it
//  (``passes(along:of:)``). It is a straight line across a gap, or a jump in
//  a corrupt file, whose regions would spend the provider's requests on
//  ground nobody walked: a GPX file whose first point is at 0°, 0° would
//  spend them all before the route began. The analysis of a line's surfaces
//  measures such a leg, and reads its regions (``HikeTrailAnalysis``).
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated extension TrailJunctionFinder {
    /// One point in each region whose graph `profile`'s junctions are read
    /// from, as `provider` keys them: every region a walked leg the finder
    /// searches runs through, and each point's own — see this file's header.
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
