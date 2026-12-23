//
//  PlausibleElevation.swift
//  OpenHikesData
//
//  Whether a height read out of somebody else's file can be ground a person
//  stood on. One that cannot is absent, and the point stays on the line.
//
//  `-9999` and `-32768` are the void markers of SRTM-derived elevation models
//  and of 16-bit altitude fields, and `0` is what plenty of loggers write when
//  they have no altitude fix. ``ElevationAccumulator`` cannot tell a one-sample
//  spike from a step: with a single `-9999` in it, a 119 m climb reported 11
//  177 m of gain. A recording's heights pass a vertical-accuracy check first.
//  ``GPXImport`` and ``CommunityRoutePayload`` have no such check, so both
//  apply this one.
//

import Algorithms
import CoreLocation
import OpenHikesShared

nonisolated public enum PlausibleElevation {
    /// Every height a walk can be at, with margin: the Dead Sea shore is at
    /// about −430 m and Everest's summit at 8 849 m.
    public static let range: ClosedRange<Double> = -500...9000

    /// How far a lone height must be from both neighbours to count as a
    /// placeholder, and how close those two neighbours must be to each other.
    public static let spikeMeters = 100.0

    /// A NaN or an infinity is outside ``range`` as well, so this is also the
    /// non-finite check.
    public static func validated(_ elevation: Double?) -> Double? {
        guard let elevation, range.contains(elevation) else { return nil }
        return elevation
    }

    /// The offsets in `samples` whose height is a placeholder sitting inside
    /// ``range``, such as the stray `0` on a walk at 1 000 m.
    ///
    /// A median-of-three over the samples that have a height. A spike also has
    /// to be steeper than one in one from either side, or a real summit on a
    /// sparse planned route would be one: 500 m above two stops a kilometre
    /// either side of it is a steep path. The distance follows every point
    /// between the heights, so a missing reading does not shorten a winding
    /// climb to a straight line.
    ///
    /// Two placeholders in a row vouch for each other and are kept, and the
    /// first and last heights have one neighbour each and are left alone. Apply
    /// ``validated(_:)`` first, so a void run's neighbours are the real heights
    /// around it.
    public static func spikes(
        in samples: [(coordinate: CLLocationCoordinate2D, elevation: Double?)]
    ) -> Set<Int> {
        let measured = samples.indices.filter { samples[$0].elevation != nil }
        var spikes = Set<Int>()
        for window in measured.windows(ofCount: 3) {
            let start = window.startIndex
            let (before, here, after) = (window[start], window[start + 1], window[start + 2])
            guard let previous = samples[before].elevation,
                  let height = samples[here].elevation,
                  let next = samples[after].elevation
            else { continue }
            let rise = abs(height - previous)
            let fall = abs(height - next)
            guard rise > spikeMeters, fall > spikeMeters, abs(next - previous) <= spikeMeters else { continue }
            let toBefore = RouteGeometry.lengthMeters(of: samples[before...here].map(\.coordinate))
            let toAfter = RouteGeometry.lengthMeters(of: samples[here...after].map(\.coordinate))
            if rise > toBefore, fall > toAfter { spikes.insert(here) }
        }
        return spikes
    }

    /// `route` with the height of every one of its ``spikes(in:)`` emptied.
    /// Each pause starts a fresh set of neighbours, as a GPX segment does.
    public static func despiked(_ route: [RouteCoordinate]) -> [RouteCoordinate] {
        var despiked = route
        for piece in route.trailRuns.pieces {
            let spikes = spikes(in: route[piece].map { ($0.clCoordinate, $0.elevation) })
            for offset in spikes { despiked[piece.lowerBound + offset].elevation = nil }
        }
        return despiked
    }
}
