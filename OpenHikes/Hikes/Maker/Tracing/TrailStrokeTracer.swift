//
//  TrailStrokeTracer.swift
//  OpenHikes
//
//  A drawn line's answer: the trail graph under it read, the line put onto
//  its paths, and the places it passes found.
//
//  The pieces are each their own file and their own suite: the match
//  (``TrailStrokeMatcher``) and the places (``TrailStopGround``) here, and
//  the stops they come to (``TrailTracePlan``) once the answer is back. This
//  is the one place they meet the device's data, and so the seam the maker's
//  controller is handed, for the reason its router and its namer are seams —
//  see *Deliberate test seams* in the repository instructions.
//
//  ## It is asked nothing about the route
//
//  Reading a graph can take seconds, and the route is the hiker's to change
//  meanwhile. So the answer is the line (``TrailTrace``), and where it joins
//  the route is worked out when it lands, against the route as it is by
//  then (``TrailDraft/settle(_:as:)``).
//
//  ## What it reads, and what it never asks
//
//  The trail graph comes from the provider the maker's legs are routed over
//  (``TrailGraphProviding/assembledGraph(covering:)``), which reads a
//  downloaded area first, then the squares it keeps, then the tile server.
//  A stroke is a hiker's own request, as a leg is. The places come from the
//  place squares alone and never from Overpass (``TrailLinePlaceReading``):
//  a place is an extra on a line the hiker drew, and no extra is worth a
//  request to a server that allows a few.
//
//  ## Never a failure
//
//  Every way this can go wrong ends in a line: with no graph to read, the
//  stroke's own shape as stops the router is asked about; with no places,
//  the line with its two ends. See `TrailLeg.swift` for the rule.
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

    /// The index a stroke was last matched over, kept for the next: a hiker
    /// draws a line and then another beside it, over the same ground.
    /// ``OverpassTrailLegRouter`` keeps one for the same reason, and says
    /// what comparing two graphs costs.
    private struct BuiltIndex {
        let graph: TrailGraph
        var value: TrailMatcherGraphIndex
    }

    private let graph: (any TrailGraphProviding)?
    private let places: (any TrailLinePlaceReading)?
    private var index: BuiltIndex?

    /// - Parameters:
    ///   - graph: the maker's trail graph. `nil` in a launch with none,
    ///     where every stroke is kept as the stops it passes.
    ///   - places: the place squares. `nil` adds no stops between a line's
    ///     ends.
    init(graph: (any TrailGraphProviding)?, places: (any TrailLinePlaceReading)?) {
        self.graph = graph
        self.places = places
    }

    func trace(_ stroke: TrailStroke, followingPaths: Bool) async -> TrailTrace {
        guard stroke.isALine else { return TrailTrace(pieces: []) }
        let pieces = await pieces(for: stroke, followingPaths: followingPaths)
        // Only a stretch on a path is cut at a place, so a line with none
        // has no use for them.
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
        var built = index.flatMap { $0.graph == ground ? $0.value : nil }
            ?? TrailMatcherGraphIndex(graph: ground, network: .walking)
        let matched = TrailStrokeMatcher.match(stroke, using: &built)
        index = BuiltIndex(graph: ground, value: built)
        return matched.isEmpty ? TrailStrokeMatcher.loose(stroke) : matched
    }

    /// One point in each region the stroke's graph has to cover: those the
    /// stroke runs through, and those within its reach either side, since
    /// the path a spot means can lie over a region's edge from it.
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
    /// Every kind of place, and from the squares alone — see the file
    /// header of `TrailStopGround.swift` for why nothing here asks Overpass.
    /// A stretch the squares cannot answer for is passed over: its places
    /// are simply not stops.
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
        return TrailPlaceCorridorSearch.kept(found, along: line, excluding: [])
    }
}
