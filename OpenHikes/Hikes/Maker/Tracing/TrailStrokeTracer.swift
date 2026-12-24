//
//  TrailStrokeTracer.swift
//  OpenHikes
//
//  A drawn line's answer: the trail graph under it read, the line put onto
//  its paths (``TrailStrokeMatcher``), and the places it passes found.
//
//  **It is asked nothing about the route.** Reading a graph can take seconds,
//  and the hiker can change the route meanwhile. So the answer is the line
//  (``TrailTrace``), and where it joins the route is worked out when it lands
//  (``TrailDraft/settleFoundLines()``).
//
//  **The graph may ask Overpass, the places never do.** A stroke is a hiker's
//  own request, as a leg is, and its graph comes from the provider the legs
//  are routed over. A place is an extra on a line the hiker drew, and is read
//  from the place squares alone (``TrailLinePlaceReading``).
//
//  **Never a failure**: with no graph, the stroke's own shape as stops; with
//  no places, the line with its two ends.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import os

/// Finds what a stroke is on the ground.
nonisolated protocol TrailStrokeTracing: Sendable {
    /// - Parameter followingPaths: whether the maker's lines follow mapped
    ///   paths on foot. Otherwise the stroke is kept as the stops it passes.
    @concurrent
    func trace(_ stroke: TrailStroke, followingPaths: Bool) async -> TrailTrace
}

/// The places a line passes, read from the app's own squares.
nonisolated protocol TrailLinePlaceReading: Sendable {
    /// Every place within a few steps of `line`, each measured along it, in
    /// walking order. Empty where the squares cannot answer.
    @concurrent
    func places(along line: [RouteCoordinate]) async -> [TrailPlaceRow]
}

actor TrailStrokeTracer: TrailStrokeTracing {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    private let graph: (any TrailGraphProviding)?
    private let places: (any TrailLinePlaceReading)?
    private var index = TrailWalkingIndex()

    /// - Parameter graph: the maker's trail graph. `nil` keeps every stroke as
    ///   the stops it passes.
    /// - Parameter places: the place squares. `nil` adds no stops between a
    ///   line's ends.
    init(graph: (any TrailGraphProviding)?, places: (any TrailLinePlaceReading)?) {
        self.graph = graph
        self.places = places
    }

    func trace(_ stroke: TrailStroke, followingPaths: Bool) async -> TrailTrace {
        guard stroke.isALine else { return TrailTrace(pieces: []) }
        let pieces = await pieces(for: stroke, followingPaths: followingPaths)
        // Only a stretch on a path is cut at a place, so a line with none has
        // no use for them.
        let passed = pieces.contains(where: \.isMatched)
            ? await places?.places(along: TrailTracePlan.line(of: pieces)) ?? []
            : []
        return TrailTrace(pieces: pieces, passed: passed)
    }

    /// The stroke on the paths under it, or as it was drawn where there are
    /// none to read.
    private func pieces(for stroke: TrailStroke, followingPaths: Bool) async -> [TrailTracePiece] {
        guard followingPaths, stroke.followsPaths, let graph else { return TrailStrokeMatcher.loose(stroke) }
        let corridor = Self.corridor(for: stroke, provider: graph)
        guard let assembled = try? await graph.assembledGraph(covering: corridor),
              let ground = assembled.graph, !ground.isEmpty else {
            Self.logger.info("A drawn line found no trail graph to follow.")
            return TrailStrokeMatcher.loose(stroke)
        }
        let matched = index.withIndex(of: ground) { TrailStrokeMatcher.match(stroke, using: &$0) }
        return matched.isEmpty ? TrailStrokeMatcher.loose(stroke) : matched
    }

    /// One point in each region the stroke's graph has to cover: those the
    /// stroke runs through, and those within its reach either side, because the
    /// path a spot means can lie over a region's edge from it.
    static func corridor(
        for stroke: TrailStroke,
        provider: any TrailGraphProviding
    ) -> [CLLocationCoordinate2D] {
        let along = TrailGraphCorridor.coordinates(along: stroke.coordinates, for: provider)
        let spots = TrailStrokeGeometry.resampled(
            stroke.coordinates.map(\.clCoordinate),
            every: stroke.reachMeters,
            limit: TrailStrokeMatcher.maximumSamples
        )
        let around = spots.flatMap { Self.corners(around: $0, reach: stroke.reachMeters) }
        return provider.firstCoordinatePerRegion(
            in: along + around,
            limit: OverpassTrailGraphProvider.maximumAssembledRegions
        )
    }

    /// The four corners of the square a spot's reach fits in.
    private static func corners(
        around spot: CLLocationCoordinate2D,
        reach: Double
    ) -> [CLLocationCoordinate2D] {
        let latitude = reach / RouteGeometry.metersPerDegreeLatitude
        let perDegree = RouteGeometry.metersPerDegreeLongitude(atLatitude: spot.latitude)
        guard perDegree > 1 else { return [] }
        let longitude = reach / perDegree
        return product([-1.0, 1], [-1.0, 1]).map { north, east in
            CLLocationCoordinate2D(
                latitude: min(max(spot.latitude + north * latitude, -90), 90),
                longitude: RouteGeometry.normalizedLongitude(spot.longitude + east * longitude)
            )
        }
    }
}

// MARK: - The places along a line

nonisolated extension TrailStopGround: TrailLinePlaceReading {
    /// Every kind of place, from the squares alone. A stretch they cannot
    /// answer for is passed over: its places are not stops.
    @concurrent
    func places(along line: [RouteCoordinate]) async -> [TrailPlaceRow] {
        guard let places, line.count > 1 else { return [] }
        var found: [TrailPlace] = []
        for area in TrailPlaceCorridorSearch.areas(along: line) {
            guard !Task.isCancelled else { return [] }
            guard case .places(let here)? = try? await places.places(
                in: CuratedTrailQuery.searchBoxes(for: area),
                showing: Set(TrailPlaceSymbol.allCases)
            ) else { continue }
            found.append(contentsOf: here)
        }
        return TrailPlaceCorridorSearch.kept(found, along: line)
    }
}
