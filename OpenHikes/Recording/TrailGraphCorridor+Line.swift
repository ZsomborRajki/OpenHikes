//
//  TrailGraphCorridor+Line.swift
//  OpenHikes
//
//  The regions of the trail graph a line's walked legs run through: what a
//  provider is handed for a line's junctions
//  (``TrailJunctionFinder/corridor(along:for:)``) and for its surfaces and
//  grades (``HikeTrailAnalysis``).
//
//  Not only the regions its points are in: a GPX file with a point every
//  kilometre runs through regions it keeps no point in, where a fork would go
//  unsaid and a path be measured as unmapped. A paused leg names nothing
//  between its ends, because it is not trail.
//
//  Each region is named once, by the first point the line has in it, or a line
//  that crosses the same regions again and again hands the provider every
//  crossing.
//
//  In line order, because a provider spends its budgets in that order, and
//  capped only by the provider
//  (``TrailGraphProviding/assembledGraph(covering:)``): a smaller cap here
//  leaves out a region a downloaded area holds, and the fork in it.

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated extension TrailGraphCorridor {
    /// One point in each region `route`'s walked legs run through, as
    /// `provider` keys them.
    static func coordinates(
        along route: [RouteCoordinate],
        for provider: any TrailGraphProviding
    ) -> [CLLocationCoordinate2D] {
        coordinates(along: route.map(\.clCoordinate), runs: route.trailRuns, for: provider)
    }

    /// One point in each region the line through `points` runs through, as
    /// `provider` keys them, in the order the line reaches them: each point's
    /// own, and before each, every region the walked leg arriving at it runs
    /// through, unless `namesBetween` refuses the leg.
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
            // None where the grid places none: past the projection's latitude,
            // or a coordinate that is not a number, which would trap in the
            // tile arithmetic.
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
