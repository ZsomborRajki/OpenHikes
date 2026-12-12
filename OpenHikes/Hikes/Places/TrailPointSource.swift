//
//  TrailPointSource.swift
//  OpenHikes
//
//  Where the places near a drawn trail come from.
//
//  One request, one answer, and nothing held in memory. What a search answers
//  goes onto the trail and the draft is what keeps it — unlike
//  ``CuratedTrailSource``, whose unit is a *relation* a hiker comes back to and
//  which therefore keeps a memory cache in front of its disk one.
//
//  **What is kept is on disk, and it is kept for one case.** A refused search
//  would otherwise draw an empty map in a valley that answered an hour ago,
//  and three of five first attempts came back `504` the day this was measured.
//  So a successful search is written down, and the failure branch of a search
//  — and nowhere else — reads it back as *what happens to be on this device
//  near here*. See ``TrailPointStore``, which owns that bargain, the cap and
//  the argument for both.
//
//  What stays refused is the *other* shape: one file per search **box**, so a
//  later search inside a stored one costs no request. That is the coverage
//  index this repository has already declined once, and a box that merely
//  overlaps answers partially while looking complete.
//
//  **Overpass is the second place asked, not the first.** The places are built
//  ahead of time into squares on the tile server — see
//  ``PlaceSquareGrid`` — and a search asks them first, through
//  ``PlaceSquareLibrary``, as the day hikes' search asks theirs, and a
//  downloaded area's squares before those (``DownloadedPlaceSquares``). An
//  answer from them is the whole of the area's places, and an empty one means
//  there are none; only where they have no answer is Overpass asked, exactly
//  as before there were squares. What the squares hold on this device, a
//  download's and those kept, is read beside the store wherever the store
//  is: see ``cachedPlaces(near:showing:limit:)``.
//
//  The manners — the rate-limit gate, the one retry a busy answer gets, the
//  `User-Agent`, the reading of a `200` carrying a `remark` — are
//  ``OverpassConversation``'s and are not written again here. This type is the
//  query, the decode and the seam.
//
//  A `struct` rather than an actor for exactly that reason: it holds nothing
//  mutable. The conversation behind it does, and that one is an actor; the
//  store is a value over a directory, like ``CuratedTrailStore``.
//

import CoreLocation
import Foundation
import OpenHikesData

/// Where the trail maker's *Search this area* gets its answers.
///
/// A protocol for the same reason ``CuratedTrailSourcing`` and
/// ``TrailLegRouting`` are: the conformance below reaches a volunteer-run
/// public API, and no suite may. It is also the seam a launch that must not
/// ask goes through by simply not having one — see
/// ``TrailPointFinder/isAvailable``, which withdraws the pill rather than
/// offering a button that cannot answer.
nonisolated protocol TrailPointSourcing: Sendable {
    /// Every place worth offering within `area` that is drawn as one of
    /// `symbols`, in no particular order.
    ///
    /// The symbols are the maker's switches — see ``TrailPlaceFilter`` — and a
    /// conformance that reaches a server leaves the others out of the request
    /// rather than out of the answer. The finder filters what comes back as
    /// well, so a stand-in that ignores them is still correct.
    ///
    /// Unordered by contract, because the order that matters is against the
    /// line the hiker is drawing and that is not a thing a source knows — see
    /// ``TrailPointRanking``.
    ///
    /// Answers `[]` rather than throwing for an area too wide to ask about —
    /// see ``TrailPointQuery/maximumRadiusMeters``. That is an answer: at that
    /// zoom a map of five hundred pins is not what anybody asked for.
    ///
    /// Throws what Overpass said, which the caller draws as a caption rather
    /// than as a broken editor: **nothing here may ever block drawing.**
    @concurrent
    func places(near area: CommunitySearchArea, showing symbols: Set<TrailPlaceSymbol>) async throws -> [TrailPlace]

    /// Places already on this device standing within `area`, drawn as one
    /// of `symbols`, nearest its centre first, asking nothing of Overpass.
    ///
    /// **What a refused search draws instead of nothing.** It makes no claim
    /// to be the area's places — nothing records which areas have been
    /// searched — so it is only ever used where the alternative is an empty
    /// map and the hiker has already been told the search was refused. The
    /// same bargain ``CuratedTrailSourcing/cachedTrails(near:limit:)`` makes
    /// one feature over, and for the same reasons.
    ///
    /// **Of the kinds asked for, before `limit` is spent.** A download holds
    /// every kind, so read of all of them, the car parks nearest the middle
    /// of the map would take the whole stand-in from a summit further out,
    /// and a caller with parking switched off would then filter them all
    /// away and draw nothing. A place drawn as no symbol is kept, as the
    /// callers' own filters keep one.
    ///
    /// Never throws. A cache with nothing in it is an answer, and this is
    /// reached on a path where something has already failed.
    @concurrent
    func cachedPlaces(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        limit: Int
    ) async -> [TrailPlace]
}

nonisolated extension TrailPointSourcing {
    /// Nothing, for a source that keeps nothing.
    ///
    /// A default rather than a requirement every conformance restates: the
    /// stand-ins a suite runs against reach no network, so there is nothing
    /// for them to have failed to reach and nothing for them to fall back to.
    @concurrent
    func cachedPlaces(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        limit: Int
    ) async -> [TrailPlace] { [] }
}

/// Places from the public Overpass API.
nonisolated struct TrailPointSource: TrailPointSourcing {
    typealias Transport = @Sendable (URLRequest) async throws -> OverpassHTTPResponse

    private let conversation: OverpassConversation
    /// Where an answer is written down, or `nil` for a launch with nowhere to
    /// write — which is what a `Caches` directory the system will not name
    /// looks like.
    private let store: TrailPointStore?
    /// The pre-built squares a search asks before it asks Overpass.
    ///
    /// `nil` for a source that has none, which is every suite's unless it
    /// passes one, and then every search is Overpass's as it always was. The
    /// composition root hands the real one over: see
    /// ``OpenHikesModel/makeTrailPointSource(squares:retryDeadline:)``.
    private let squares: PlaceSquareLibrary?

    /// - Parameters:
    ///   - clock: See *Deliberate test seams* in the repository instructions.
    ///     The rate-limit gate is only observable against time somebody else
    ///     is holding, and so is a stored place's age.
    ///   - directory: where answers are kept. `nil` keeps nothing, which is
    ///     what a suite about the wire format wants.
    ///   - squares: the pre-built squares asked first, or `nil` for none.
    ///   - retryDeadline: the launch's one Overpass deadline, which a `429`
    ///     any caller earns sets for all of them. See
    ///     ``OverpassRetryDeadline``.
    ///   - transport: `nil` builds the live one, which is the only thing here
    ///     that reaches the network.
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

    /// `symbols` defaults to every one, which is a search with no switch
    /// turned off.
    func places(
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol> = Set(TrailPlaceSymbol.allCases)
    ) async throws -> [TrailPlace] {
        let boxes = TrailPointQuery.searchBoxes(for: area)
        guard let query = TrailPointQuery.query(in: boxes, symbols: symbols) else { return [] }
        // The squares first. An answer from them, an empty one included, is
        // the area's places, and asking Overpass to confirm it would bring
        // the wait back. Theirs is kept as squares, not in the store.
        if case .places(let prebuilt) = try await squares?.places(in: boxes, showing: symbols) ?? .uncovered {
            return prebuilt
        }
        let found = try await conversation.fetch(
            query,
            awaiting: TrailPointQuery.timeoutSeconds
        ) { body in
            try TrailPointDecoding.found(in: body, showing: symbols)
        }
        // Written before the answer is handed back, and everything Overpass
        // said rather than the forty that will be drawn: which forty those are
        // was decided against the line as it stood, and a hiker who has drawn
        // somewhere else since would come back to a fall-back ranked for a
        // trail they no longer have. See ``TrailPointStore``.
        store?.save(found)
        return found
    }

    /// `@concurrent` rather than taking the caller's isolation, for the reason
    /// ``CuratedTrailSource/cachedTrails(near:limit:)`` is: it reads every file
    /// in the cache directory, which is not work to do on the actor a hiker is
    /// waiting on — and it is what the requirement asks for, so a version
    /// without it would be witnessed by the protocol extension's `[]` instead
    /// and this would quietly never run.
    ///
    /// The squares this device holds, a download's and those kept, are read
    /// beside the store, and a place both hold is offered once, from its
    /// square.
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

    /// The `limit` places of `kept` and `stored` nearest `center`, each
    /// element once and from its square, and every place that is no element.
    nonisolated static func merged(
        kept: [TrailPlace],
        stored: [TrailPlace],
        around center: CLLocationCoordinate2D,
        limit: Int
    ) -> [TrailPlace] {
        TrailPointRanking.nearest((kept + stored).oneOfEachElement(), to: center, limit: limit)
    }
}
