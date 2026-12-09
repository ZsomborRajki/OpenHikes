//
//  TrailJunctionFinder+Corridor.swift
//  OpenHikes
//
//  Which of the trail graph's regions a line's junctions are read from.
//
//  A provider keys its regions by the coordinates it is handed
//  (``TrailGraphProviding/region(containing:)``), and a line's points are
//  not all the ground it covers. A GPX file with a point every kilometre or
//  two runs straight through regions it keeps no point in, and a fork there
//  is on the line as much as one beside a point: handed the points alone, a
//  provider never reads that region, and the fork goes unsaid even with the
//  region downloaded. So each walked leg also names the regions it runs
//  through between its two points, walked through the grid as a drawn leg's
//  are (``TrailGraphCorridor``), in the order the line reaches them. That is
//  the order a provider fetches in and caps at, so a line asks for no more
//  than it did (``TrailGraphProviding/maximumPrefetchRegions``), and spends
//  what it asks on its own ground from the start.
//
//  Two kinds of leg name nothing between their ends, because no junction is
//  looked for along them (``passes(along:of:)``). A paused leg is a drive or
//  a lift, not trail (`RouteBoundary` in `AGENTS.md`). And a leg too long to
//  be searched (``Network/searches(_:_:within:)``) is a straight line across
//  a gap, or a jump in a corrupt file, whose regions would spend the
//  provider's requests on ground nobody walked.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated extension TrailJunctionFinder {
    /// The points whose regions hold the graph `profile`'s junctions are read
    /// from: each of its own, and before each, a point in every region the
    /// walked leg arriving at it runs through on the way — see this file's
    /// header.
    ///
    /// A leg names at most as many regions as one route fetches, which a leg
    /// short enough to be searched passes only far from the equator.
    static func corridor(along profile: RouteProfile) -> [CLLocationCoordinate2D] {
        let distances = profile.distances
        var corridor: [CLLocationCoordinate2D] = []
        corridor.reserveCapacity(profile.coordinates.count)
        var previous: (point: CLLocationCoordinate2D, region: TrailGraphRegion?)?
        for (index, point) in profile.coordinates.enumerated() {
            // None where a provider places none: past the projection's
            // latitude, or a coordinate that is not a number.
            let region = Mercator.isRepresentable(latitude: point.latitude, longitude: point.longitude)
                ? TrailGraphRegion(containing: point, zoom: TrailGraphSquareGrid.regionZoom)
                : nil
            // A leg inside one region crosses no other: a region is a square
            // in Web Mercator, and the leg a straight line there.
            if let previous, let region, let from = previous.region, from != region,
               distances[index] > distances[index - 1],
               Network.searches(previous.point, point, within: nodeReachMeters) {
                corridor += TrailGraphCorridor.regionCenters(
                    between: previous.point,
                    and: point,
                    limit: OverpassTrailGraphProvider.maximumPrefetchRegions
                )
            }
            corridor.append(point)
            previous = (point, region)
        }
        return corridor
    }
}
