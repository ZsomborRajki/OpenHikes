//
//  TrailBreakdown.swift
//  OpenHikes
//
//  How much of a route runs in each category of some OSM tag, and the one
//  walk over the trail graph that measures it. Surface and difficulty are
//  measured by that same walk, so they cannot drift apart; a category
//  supplies only what differs between them.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

/// A category a stretch of route can be attributed to by reading one OSM tag.
/// How one is presented is ``TrailCategoryPresentation``'s: the analysis has
/// no view layer.
nonisolated protocol TrailCategory: Hashable, Sendable {
    /// The presentation order, and the tie-break between two categories
    /// covering the same distance.
    static var displayOrdering: [Self] { get }
    static var unknown: Self { get }
    /// What a stretch with no way beneath it is called.
    static var unmapped: Self { get }
    /// The category one way's tags put it in.
    init(edge: TrailGraphEdge)
}

nonisolated extension TrailCategory {
    var displayOrder: Int {
        Self.displayOrdering.firstIndex(of: self) ?? Self.displayOrdering.count
    }

    /// Whether this category came from actual OSM tagging.
    var isSurveyed: Bool { self != .unknown && self != .unmapped }
}

nonisolated struct TrailBreakdown<Category: TrailCategory>: Equatable, Sendable {
    nonisolated struct Share: Identifiable, Equatable, Sendable {
        var id: Category { category }
        let category: Category
        let meters: Double
        let fraction: Double
    }

    /// Every category with a non-zero share, surveyed ones first and longest
    /// first within each group.
    let shares: [Share]
    /// The sum of the shares rather than ``Hike/distanceMeters``, so the
    /// fractions add up to exactly 1. It leaves out every leg a pause opened
    /// too.
    let totalMeters: Double

    static var empty: Self { Self(shares: [], totalMeters: 0) }

    var isEmpty: Bool { shares.isEmpty }

    /// How much of the route OSM actually describes. A low value means the
    /// percentages are drawn from a small sample.
    var surveyedFraction: Double {
        shares.reduce(0) { total, share in
            share.category.isSurveyed ? total + share.fraction : total
        }
    }

    private init(shares: [Share], totalMeters: Double) {
        self.shares = shares
        self.totalMeters = totalMeters
    }

    init(metersByCategory: [Category: Double]) {
        let total = metersByCategory.values.reduce(0, +)
        guard total > 0 else {
            self = .empty
            return
        }
        totalMeters = total
        shares = metersByCategory
            .filter { _, meters in meters > 0 }
            .map { category, meters in
                Share(
                    category: category,
                    meters: meters,
                    fraction: meters / total
                )
            }
            .sorted { lhs, rhs in
                if lhs.category.isSurveyed != rhs.category.isSurveyed {
                    return lhs.category.isSurveyed
                }
                if lhs.meters != rhs.meters { return lhs.meters > rhs.meters }
                return lhs.category.displayOrder < rhs.category.displayOrder
            }
    }
}

typealias TrailSurfaceBreakdown = TrailBreakdown<TrailSurface>
typealias TrailDifficultyBreakdown = TrailBreakdown<TrailDifficulty>

// MARK: - Analysis

nonisolated enum TrailBreakdownAnalyzer {
    /// How far a sample may sit from a way that still explains it. An imported
    /// GPX can be a good 20 m off a correctly mapped trail under tree cover.
    static let toleranceMeters = 25.0
    /// Target spacing between samples: small enough to catch the short paved
    /// connectors between trails, large enough that a five-hour track is a few
    /// thousand lookups. ``maximumStepsPerSegment`` wins on a very long
    /// segment.
    static let samplingStepMeters = 20.0
    /// How much closer a rival way has to be before a sample abandons the way
    /// the last one used, or a route between a path and the road beside it
    /// alternates between them.
    ///
    /// Well under half of ``samplingStepMeters``: the first sample past a
    /// junction sits half a step beyond it, so a genuine turn is never held on
    /// to.
    static let wayStickinessMeters = 5.0
    /// Ceiling on the samples of one segment, for a corrupt coordinate.
    static let maximumStepsPerSegment = 512
    private static let cancellationCheckInterval = 255

    /// Attributes every meter of `route` to a surface and to a difficulty.
    ///
    /// A read-only measurement, not a match: the HMM matcher answers a leg it
    /// is unsure about with a straight line, which has no tagging. A stretch
    /// with no way beneath it is ``TrailCategory/unmapped``, and one on an
    /// untagged way ``TrailCategory/unknown``.
    @concurrent
    static func surfaceAndDifficulty(
        route: [RouteCoordinate],
        graph: TrailGraph
    ) async throws(CancellationError) -> (surface: TrailSurfaceBreakdown, difficulty: TrailDifficultyBreakdown) {
        assertOffMainThread(
            "Trail breakdown analysis must stay off the main thread"
        )
        var surfaceMeters: [TrailSurface: Double] = [:]
        var difficultyMeters: [TrailDifficulty: Double] = [:]
        try walk(route: route, graph: graph) { sample in
            surfaceMeters[sample.category(as: TrailSurface.self), default: 0] += sample.meters
            difficultyMeters[sample.category(as: TrailDifficulty.self), default: 0] += sample.meters
        }
        return (
            TrailBreakdown(metersByCategory: surfaceMeters),
            TrailBreakdown(metersByCategory: difficultyMeters)
        )
    }

    /// The same measurement for one tag, kept in route order, with the geometry
    /// to draw it. From the same walk, so the map's colors and the legend's
    /// percentages are one answer.
    ///
    /// Consecutive runs share their boundary point, except across a pause.
    @concurrent
    static func runs<Category: TrailCategory>(
        of categoryType: Category.Type,
        route: [RouteCoordinate],
        graph: TrailGraph
    ) async throws(CancellationError) -> [TrailCategoryRun<Category>] {
        assertOffMainThread(
            "Trail breakdown analysis must stay off the main thread"
        )
        var builder = TrailCategoryRunBuilder<Category>()
        try walk(route: route, graph: graph) { sample in
            builder.add(sample)
        }
        return builder.finish()
    }

    /// Every sample along `route`, in order, with the way beneath it, or none.
    ///
    /// Only the route's ``TrailRuns/walkedLegs`` are sampled, because a pause
    /// is not trail. The first sample after one says so, and a run ends there
    /// even where the same category carries on beyond it.
    private static func walk(
        route: [RouteCoordinate],
        graph: TrailGraph,
        visit: (TrailWalkSample) -> Void
    ) throws(CancellationError) {
        guard route.count > 1, !graph.isEmpty else { return }
        let index = TrailMatcherGraphIndex(graph: graph)
        guard !index.edges.isEmpty else { return }

        var previousWayID: Int64?
        var samplesTaken = 0
        var resumesAfterPause = false
        let runs = route.trailRuns
        let pausedLegs = Set(runs.pausedLegs)

        for leg in runs.walkedLegs {
            if pausedLegs.contains(leg - 1) { resumesAfterPause = true }
            let from = route[leg].clCoordinate
            let to = route[leg + 1].clCoordinate
            let segmentMeters = RouteGeometry.distanceMeters(from: from, to: to)
            guard segmentMeters.isFinite, segmentMeters > 0 else { continue }

            let steps = min(
                max(Int((segmentMeters / samplingStepMeters).rounded(.up)), 1),
                maximumStepsPerSegment
            )
            let stepMeters = segmentMeters / Double(steps)
            for step in 0..<steps {
                if samplesTaken.isMultiple(of: cancellationCheckInterval),
                   Task.isCancelled { throw CancellationError() }
                samplesTaken += 1
                // The midpoint of each sub-step, so a sample never lands
                // exactly on a junction of two differently tagged ways.
                let sample = RouteGeometry.interpolate(
                    from: from,
                    to: to,
                    fraction: (Double(step) + 0.5) / Double(steps)
                )
                let edgeIndex = nearestEdgeIndex(
                    to: sample,
                    in: index,
                    preferringWay: previousWayID
                )
                let edge = edgeIndex.map { index.edges[$0] }
                previousWayID = edge?.id.wayID
                visit(
                    TrailWalkSample(
                        edge: edge,
                        from: from,
                        to: to,
                        step: step,
                        steps: steps,
                        meters: stepMeters,
                        resumesAfterPause: resumesAfterPause
                    )
                )
                resumesAfterPause = false
            }
        }
    }

    /// The closest way to `coordinate`, preferring the previous sample's: see
    /// ``wayStickinessMeters``.
    static func nearestEdgeIndex(
        to coordinate: CLLocationCoordinate2D,
        in index: TrailMatcherGraphIndex,
        preferringWay preferredWayID: Int64?
    ) -> Int? {
        var best: (edgeIndex: Int, offRouteMeters: Double)?
        var preferred: (edgeIndex: Int, offRouteMeters: Double)?

        index.forEachProjection(of: coordinate, within: toleranceMeters) { projection in
            let offRouteMeters = projection.offRouteMeters
            if offRouteMeters < (best?.offRouteMeters ?? .infinity) {
                best = (projection.edgeIndex, offRouteMeters)
            }
            if index.edges[projection.edgeIndex].id.wayID == preferredWayID,
               offRouteMeters < (preferred?.offRouteMeters ?? .infinity) {
                preferred = (projection.edgeIndex, offRouteMeters)
            }
        }

        guard let best else { return nil }
        if let preferred,
           preferred.offRouteMeters
           <= best.offRouteMeters + wayStickinessMeters { return preferred.edgeIndex }
        return best.edgeIndex
    }
}

// MARK: - Runs

/// One unbroken stretch of route in a single category.
nonisolated struct TrailCategoryRun<Category: TrailCategory>: Sendable {
    let category: Category
    /// Never fewer than two.
    let coordinates: [CLLocationCoordinate2D]
    /// The stretch as distances along the route, on the elevation graph's own
    /// axis: a paused leg has no sample, so it is no distance here either.
    let meters: ClosedRange<Double>
}

/// One sub-step of a route segment and the way beneath it, if any is within
/// tolerance.
nonisolated struct TrailWalkSample {
    let edge: TrailGraphEdge?
    let from: CLLocationCoordinate2D
    let to: CLLocationCoordinate2D
    let step: Int
    let steps: Int
    let meters: Double
    /// Whether a pause opened the leg before this sample's segment.
    let resumesAfterPause: Bool

    func category<Category: TrailCategory>(as _: Category.Type) -> Category {
        edge.map(Category.init(edge:)) ?? .unmapped
    }

    // Worked out only when asked, because a breakdown never asks.

    var endsSegment: Bool { step == steps - 1 }

    var start: CLLocationCoordinate2D {
        step == 0 ? from : RouteGeometry.interpolate(from: from, to: to, fraction: Double(step) / Double(steps))
    }

    var end: CLLocationCoordinate2D {
        endsSegment ? to : RouteGeometry.interpolate(from: from, to: to, fraction: Double(step + 1) / Double(steps))
    }
}

/// Folds samples into runs as they arrive.
///
/// A sample continuing the run adds a point only at a route vertex: the
/// sub-steps between are collinear. The last sample's end is kept aside, for
/// a run that closes mid-segment.
nonisolated struct TrailCategoryRunBuilder<Category: TrailCategory> {
    private var runs: [TrailCategoryRun<Category>] = []
    private var category: Category?
    private var coordinates: [CLLocationCoordinate2D] = []
    private var pendingEnd: CLLocationCoordinate2D?
    private var traveled = 0.0
    private var runStart = 0.0

    mutating func add(_ sample: TrailWalkSample) {
        let sampleCategory: Category = sample.category(as: Category.self)
        if sampleCategory != category || sample.resumesAfterPause {
            close()
            category = sampleCategory
            coordinates = [sample.start]
            runStart = traveled
        }
        traveled += sample.meters
        if sample.endsSegment {
            coordinates.append(sample.to)
            pendingEnd = nil
        } else {
            pendingEnd = sample.end
        }
    }

    mutating func finish() -> [TrailCategoryRun<Category>] {
        close()
        return runs
    }

    private mutating func close() {
        guard let category else { return }
        if let pendingEnd { coordinates.append(pendingEnd) }
        if coordinates.count > 1 {
            runs.append(TrailCategoryRun(category: category, coordinates: coordinates, meters: runStart...traveled))
        }
        self.category = nil
        coordinates = []
        pendingEnd = nil
    }
}
