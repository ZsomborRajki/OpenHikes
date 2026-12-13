//
//  TrailGraphCorridor+Line.swift
//  OpenHikes
//
//  The regions of the trail graph a line's walked legs run through: what a
//  provider is handed for a line's junctions
//  (``TrailJunctionFinder/corridor(along:for:)``) and for its surfaces and
//  grades (``HikeTrailAnalysis``).
//
//  ## Not only the regions its points are in
//
//  A provider keys its regions by the coordinates it is handed
//  (``TrailGraphProviding/region(containing:)``), and a line's points are
//  not all the ground it covers. A GPX file with a point every kilometre or
//  two runs straight through regions it keeps no point in. Handed the points
//  alone, a provider never reads such a region: a fork there went unsaid
//  even with the region downloaded, and the path there was measured as
//  unmapped, a wrong number written into the hike's breakdown and kept. So
//  each walked leg also names the regions it runs through between its two
//  points, walked through the grid as a drawn leg's are, in the order the
//  line reaches them.
//
//  A paused leg names nothing between its ends: it is a drive or a lift,
//  not trail (`RouteBoundary` in `AGENTS.md`), and neither the junction
//  finder nor the analyzer reads along it. A reader may refuse more legs
//  than that, and says why where it does.
//
//  ## One point a region
//
//  Each region is named once, by the first point the line has in it, as the
//  provider keys it, and a point the provider or the grid places nowhere is
//  left out, as the provider passes it over. A line that crosses the same regions again
//  and again would otherwise hand the provider every crossing, each of which
//  it keys again: a line zigzagging over one long leg twenty thousand times
//  was half a million coordinates for 27 regions.
//
//  ## The provider spends its own budgets
//
//  Line order is the order a provider spends its budgets in
//  (``TrailGraphProviding/assembledGraph(covering:)``): the network's on the
//  first ``TrailGraphProviding/maximumPrefetchRegions`` regions the line
//  reaches, so a line asks for no more than it did and spends what it asks
//  on its own ground from the start, and a download's on the rest, up to
//  ``TrailGraphProviding/maximumAssembledRegions``. So a leg names every
//  region it crosses, up to that last as a backstop, and leaves the cutting
//  to the provider. Capped here at the network's budget, a leg far north,
//  where the regions are shortest, left out a region a downloaded area
//  holds, and the fork in it. A region named here that cannot be read is
//  one the graph lacks (``AssembledTrailGraph/missingRegions``), as a
//  point's region would be.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated extension TrailGraphCorridor {
    /// One point in each region `route`'s walked legs run through, as
    /// `provider` keys them — see this file's header.
    static func coordinates(
        along route: [RouteCoordinate],
        for provider: any TrailGraphProviding
    ) -> [CLLocationCoordinate2D] {
        coordinates(along: route.map(\.clCoordinate), runs: route.trailRuns, for: provider)
    }

    /// One point in each region the line through `points` runs through, as
    /// `provider` keys them, in the order the line reaches them: each
    /// point's own, and before each, every region the walked leg arriving
    /// at it runs through on the way, unless `namesBetween` refuses the leg.
    ///
    /// - Parameter runs: the line cut at its pauses, whose paused legs name
    ///   nothing between their ends.
    static func coordinates(
        along points: [CLLocationCoordinate2D],
        runs: TrailRuns,
        for provider: any TrailGraphProviding,
        namingBetween namesBetween: (CLLocationCoordinate2D, CLLocationCoordinate2D) -> Bool = { _, _ in true }
    ) -> [CLLocationCoordinate2D] {
        let pausedLegs = Set(runs.pausedLegs)
        var named: Set<TrailGraphRegion> = []
        var corridor: [CLLocationCoordinate2D] = []
        func name(_ coordinate: CLLocationCoordinate2D) {
            guard let region = provider.region(containing: coordinate), named.insert(region).inserted else { return }
            corridor.append(coordinate)
        }
        var previous: (point: CLLocationCoordinate2D, region: TrailGraphRegion?)?
        for (index, point) in points.enumerated() {
            // None where the grid places none: past the projection's
            // latitude, or a coordinate that is not a number, which would
            // trap in the tile arithmetic.
            let region = Mercator.isRepresentable(latitude: point.latitude, longitude: point.longitude)
                ? TrailGraphRegion(containing: point, zoom: TrailGraphSquareGrid.regionZoom)
                : nil
            // A leg inside one region crosses no other: a region is a square
            // in Web Mercator, and the leg a straight line there.
            if let previous, let region, let from = previous.region, from != region,
               !pausedLegs.contains(index - 1),
               namesBetween(previous.point, point) {
                regionCenters(
                    between: previous.point,
                    and: point,
                    limit: OverpassTrailGraphProvider.maximumAssembledRegions
                ).forEach(name)
            }
            if region != nil { name(point) }
            previous = (point, region)
        }
        return corridor
    }
}
