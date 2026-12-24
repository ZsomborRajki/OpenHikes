//
//  SharedTrailSnapshot+Pauses.swift
//  OpenHikesShared
//
//  The widget's line, decimated without losing its pauses.
//

public extension SharedTrailSnapshot {
    /// How many pauses are sure to keep both their ends in the widget's line:
    /// more than a hiker takes on one walk. A GPX file can break into hundreds,
    /// whose shortest gaps then decimate like any other leg.
    static let pauseBudget = 30

    var runs: TrailRuns {
        TrailRuns(pointCount: polyline.count, pauseIndices: pauseIndices)
    }

    /// The widget's line for `route`: at most `maxPoints` points, as
    /// ``TrailRuns/keptPoints(pointBudget:pauseBudget:gapMeters:)`` keeps them,
    /// and the indices of those a pause arrives at.
    static func line<Element>(
        of route: [Element],
        cutAt runs: TrailRuns,
        maxPoints: Int = 180,
        pauseBudget: Int = pauseBudget,
        coordinate: (Element) -> CodableCoordinate
    ) -> (polyline: [CodableCoordinate], pauseIndices: [Int]) {
        assert(runs.pointCount == route.count, "the runs of another line")
        let kept = runs.keptPoints(pointBudget: maxPoints, pauseBudget: pauseBudget) { leg in
            let start = coordinate(route[leg]), end = coordinate(route[leg + 1])
            return Geodesy.distanceMeters(
                fromLatitude: start.latitude,
                longitude: start.longitude,
                toLatitude: end.latitude,
                longitude: end.longitude
            )
        }.routeIndices
        // Every pause that kept both its ends, and not the budget's alone: one
        // left unnamed is drawn as trail. A leg the stride drew across a pause
        // also has walking in it, and is drawn as the line.
        let paused = Set(runs.pausedLegs)
        let pauseIndices = kept.indices.dropFirst().filter { position in
            kept[position] == kept[position - 1] + 1 && paused.contains(kept[position - 1])
        }
        return (kept.map { coordinate(route[$0]) }, pauseIndices)
    }
}
