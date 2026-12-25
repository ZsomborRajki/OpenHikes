//
//  TrailPointSource.swift
//  OpenHikes
//
//  Where the places near a trail come from: the pre-built squares first
//  (``PlaceSquareLibrary``), and Overpass only where they have no answer. An
//  empty answer from the squares means there are no places.
//
//  What Overpass answers is written down for a search it refuses later: see
//  ``TrailPointStore``. The rate-limit gate, the one retry and the reading of
//  an answer are ``OverpassConversation``'s.
//

import CoreLocation
import Foundation
import OpenHikesData

/// Where a place search gets its answers. A protocol because the conformance
/// below reaches a volunteer-run public API, and no suite may.
nonisolated protocol TrailPointSourcing: Sendable {
    /// Every place worth offering within `area` that is drawn as one of
    /// `symbols`, in no particular order: ``TrailPointRanking`` knows the line,
    /// and a source does not.
    ///
    /// A conformance that reaches a server leaves the other kinds out of the
    /// request. Answers `[]` for an area wider than
    /// ``TrailPointQuery/maximumRadiusMeters``. Throws what Overpass said,
    /// which the caller draws as a caption: **nothing here may ever block
    /// drawing.**
    @concurrent
    func places(near area: CommunitySearchArea, showing symbols: Set<TrailPlaceSymbol>) async throws -> [TrailPlace]

    /// Places already on this device standing within `area`, drawn as one of
    /// `symbols`, nearest its center first, asking nothing of Overpass.
    ///
    /// What *Add Place* offers before its search answers, and what a refused
    /// search draws. It is never the area's places, because nothing records
    /// which areas have been searched.
    ///
    /// The kinds are chosen before `limit` is spent, or the car parks nearest
    /// the middle of the map would take the whole answer from a summit further
    /// out, and a caller with parking switched off would draw nothing. A place
    /// drawn as no symbol is kept.
    @concurrent
    func cachedPlaces(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        limit: Int
    ) async -> [TrailPlace]
}

nonisolated extension TrailPointSourcing {
    /// Nothing, for a source that keeps nothing.
    @concurrent
    func cachedPlaces(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        limit: Int
    ) async -> [TrailPlace] { [] }

    /// What the source has within `area`, or, where it was refused, what this
    /// device keeps of it, beside the refusal. Throws only a cancellation.
    ///
    /// The kinds are chosen here as well as in the request, before a caller
    /// spends any of its limit on one that is switched off: a source is only
    /// asked to leave the others out.
    @concurrent
    func placesOrKept(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>
    ) async throws(CancellationError) -> (places: [TrailPlace], outage: CuratedTrailOutage?) {
        let found: [TrailPlace]
        var outage: CuratedTrailOutage?
        do {
            found = try await places(near: area, showing: symbols)
        } catch {
            guard let refusal = CuratedTrailOutage(error) else { throw CancellationError() }
            outage = refusal
            found = await cachedPlaces(near: area, showing: symbols, limit: TrailPointQuery.maximumStoredResults)
        }
        return (found.compactMap { $0.drawn(showing: symbols) }, outage)
    }
}

/// Places from the pre-built squares, and otherwise from the public Overpass
/// API.
nonisolated struct TrailPointSource: TrailPointSourcing {
    typealias Transport = @Sendable (URLRequest) async throws -> OverpassHTTPResponse

    private let conversation: OverpassConversation
    /// Where an answer is written down, or `nil` for a launch with nowhere to
    /// write.
    private let store: TrailPointStore?
    /// The squares asked before Overpass, or `nil` for a source that has none,
    /// as every suite's is unless it passes one.
    private let squares: PlaceSquareLibrary?

    /// - Parameters:
    ///   - clock: See *Deliberate test seams* in AGENTS.md. The rate-limit gate
    ///     and a stored place's age are read against it.
    ///   - directory: Where answers are kept. `nil` keeps nothing.
    ///   - squares: The pre-built squares asked first, or `nil` for none.
    ///   - retryDeadline: The launch's one Overpass deadline, which a `429` any
    ///     caller earns sets for all of them.
    ///   - transport: `nil` builds the live one, the only thing here that
    ///     reaches the network.
    init(
        endpoint: URL = OverpassRequest.defaultEndpoint,
        clock: @escaping @Sendable () -> Date = { Date() },
        pause: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        },
        directory: URL? = TrailPointStore.defaultDirectory(),
        squares: PlaceSquareLibrary? = nil,
        retryDeadline: OverpassRetryDeadline = OverpassRetryDeadline(),
        transport: Transport? = nil
    ) {
        conversation = OverpassConversation(
            subject: "a place search",
            endpoint: endpoint,
            clock: clock,
            pause: pause,
            retryDeadline: retryDeadline,
            transport: transport
        )
        store = directory.map { TrailPointStore(directory: $0, clock: clock) }
        self.squares = squares
    }

    func places(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol> = Set(TrailPlaceSymbol.allCases)
    ) async throws -> [TrailPlace] {
        let boxes = TrailPointQuery.searchBoxes(for: area)
        guard let query = TrailPointQuery.query(in: boxes, symbols: symbols) else { return [] }
        // An answer from the squares, an empty one included, is the area's
        // places. It is kept as squares and not in the store.
        if case .places(let prebuilt) = try await squares?.places(in: boxes, showing: symbols) ?? .uncovered {
            return prebuilt
        }
        let found = try await conversation.fetch(
            query,
            awaiting: TrailPointQuery.timeoutSeconds
        ) { body in
            try TrailPointDecoding.found(in: body, showing: symbols)
        }
        // Everything Overpass said, and not only what will be drawn: that was
        // chosen against the line as it stood.
        store?.save(found)
        return found
    }

    /// `@concurrent`, because it reads every file in the cache directory. The
    /// requirement says it too: a version without it would be witnessed by the
    /// protocol extension's `[]`, and this would quietly never run.
    ///
    /// The squares this device holds are read beside the store, and a place
    /// both hold is offered once, from its square.
    @concurrent
    func cachedPlaces(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        limit: Int
    ) async -> [TrailPlace] {
        let kept = await squares?.keptPlaces(near: area, showing: symbols, limit: limit) ?? []
        let stored = store?.places(near: area, showing: symbols, limit: limit) ?? []
        guard !kept.isEmpty else { return stored }
        return Self.merged(kept: kept, stored: stored, around: area.coordinate, limit: limit)
    }

    /// The `limit` places of `kept` and `stored` nearest `center`, each element
    /// once and from its square, and every place that is no element.
    nonisolated static func merged(
        kept: [TrailPlace],
        stored: [TrailPlace],
        around center: CLLocationCoordinate2D,
        limit: Int
    ) -> [TrailPlace] {
        TrailPointRanking.nearest((kept + stored).oneOfEachElement(), to: center, limit: limit)
    }
}
