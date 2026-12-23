//
//  SharedTrailSnapshot+Pauses.swift
//  OpenHikesShared
//
//  The widget's line, decimated without losing its pauses.
//
//  A plain stride (``decimatedIndices(count:maxPoints:)``) can drop either
//  end of a paused leg, and the leg it then draws is a drive folded into a
//  stretch of walking. So both ends of as many pauses as
//  ``SharedTrailSnapshot/pauseEndBudget`` allows are kept, longest first, and
//  the stride takes the rest. The watch does the same with
//  ``WatchTrailPackage/pauseBudget``.
//

public extension SharedTrailSnapshot {
    /// How many of the widget's points may go on the ends of paused legs:
    /// thirty separate pauses, more than a hiker takes on one walk. A GPX file
    /// can break into hundreds, whose shortest gaps then decimate like any
    /// other leg.
    static let pauseEndBudget = 60

    var runs: TrailRuns {
        TrailRuns(pointCount: polyline.count, pauseIndices: pauseIndices)
    }

    /// The widget's line for `route`: at most `maxPoints` points, and the
    /// indices of the kept points a kept pause arrives at. Pauses go longest
    /// first, as the crow flies: a short one is a hairline at this size
    /// whichever way it is drawn.
    static func line<Element>(
        of route: [Element],
        cutAt runs: TrailRuns,
        maxPoints: Int = 180,
        pauseEndBudget: Int = pauseEndBudget,
        coordinate: (Element) -> CodableCoordinate
    ) -> (polyline: [CodableCoordinate], pauseIndices: [Int]) {
        assert(runs.pointCount == route.count, "the runs of another line")
        let kept = keptIndices(
            count: route.count,
            maxPoints: maxPoints,
            pausedLegs: pausedLegsByLength(runs.pausedLegs, in: route, coordinate: coordinate),
            pauseEndBudget: pauseEndBudget
        )
        // Only a leg whose two ends are next to each other on the route: one
        // the stride drew across a pause also has walking in it, and is drawn
        // as the line.
        let paused = Set(runs.pausedLegs)
        let pauseIndices = kept.indices.dropFirst().filter { position in
            kept[position] == kept[position - 1] + 1 && paused.contains(kept[position - 1])
        }
        return (kept.map { coordinate(route[$0]) }, pauseIndices)
    }

    /// Which of `count` points the line keeps: the ends of `pausedLegs`, in the
    /// order given, until `pauseEndBudget` is spent, and
    /// ``decimatedIndices(count:maxPoints:keeping:)`` for the rest. Internal so
    /// the bound can be tested without building a route.
    internal static func keptIndices(
        count: Int,
        maxPoints: Int,
        pausedLegs: [Int],
        pauseEndBudget: Int
    ) -> [Int] {
        guard count > maxPoints else { return Array(0..<max(0, count)) }
        // Two are left for the stride at least, so the route's first and last
        // points are always kept.
        let budget = min(pauseEndBudget, maxPoints - 2)
        var ends = Set<Int>()
        for leg in pausedLegs where leg >= 0 && leg + 1 < count {
            let added = [leg, leg + 1].filter { !ends.contains($0) }
            guard ends.count + added.count <= budget else { continue }
            ends.formUnion(added)
        }
        return decimatedIndices(count: count, maxPoints: maxPoints, keeping: ends)
    }

    private static func pausedLegsByLength<Element>(
        _ legs: [Int],
        in route: [Element],
        coordinate: (Element) -> CodableCoordinate
    ) -> [Int] {
        let lengths = legs.map { leg in
            let start = coordinate(route[leg]), end = coordinate(route[leg + 1])
            let meters = WatchGeodesy.distanceMeters(
                fromLatitude: start.latitude,
                longitude: start.longitude,
                toLatitude: end.latitude,
                longitude: end.longitude
            )
            // A non-finite coordinate would make the order below inconsistent.
            return meters.isFinite ? meters : 0
        }
        return legs.indices
            .sorted { lengths[$0] != lengths[$1] ? lengths[$0] > lengths[$1] : $0 < $1 }
            .map { legs[$0] }
    }
}
