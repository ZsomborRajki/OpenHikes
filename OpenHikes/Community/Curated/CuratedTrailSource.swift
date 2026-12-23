//
//  CuratedTrailSource.swift
//  OpenHikes
//
//  Where the curated hikes come from: the pre-built squares on the OpenHikes
//  tile server (``TrailCellLibrary``) where they reach, Overpass where they do
//  not, and a memory of what either answered.
//
//  The squares are asked first, because Overpass's answer is a wait. A search
//  wider than ``CuratedTrailQuery/maximumOverpassRadiusMeters`` is the squares'
//  alone, and fails with ``CuratedTrailSearchRefusal`` where they have no
//  answer for it.
//
//  Cached by relation, never by map tile as ``OverpassTrailGraphProvider``
//  caches: a community search can cover well over a hundred z12 tiles. Reads go
//  memory, then ``CuratedTrailStore``, then Overpass. Routes with a line are
//  kept in both; a relation with nothing to draw is remembered for the launch
//  only.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OrderedCollections

/// Why a search the squares could not answer was not put to Overpass instead.
/// Thrown rather than answered as `[]`, because an empty answer says there are
/// no waymarked day hikes here.
nonisolated enum CuratedTrailSearchRefusal: Error, Equatable {
    /// The area is wider than ``CuratedTrailQuery/maximumOverpassRadiusMeters``.
    case widerThanOverpassIsAsked
}

/// What a listing pass came back with.
nonisolated struct CuratedListing: Equatable, Sendable {
    /// The listed routes, nearest the area's middle first.
    var trails: [CuratedTrail]
    /// Why routes of the area may be missing: the rows are
    /// ``TrailCellAnswer/partial(_:)``, and Overpass could not make them whole.
    /// `nil` when the rows are the whole answer.
    var gap: CuratedTrailOutage?

    init(trails: [CuratedTrail], gap: CuratedTrailOutage? = nil) {
        self.trails = trails
        self.gap = gap
    }
}

/// What a geometry pass came back with.
nonisolated struct CuratedCompletion: Equatable, Sendable {
    /// The listed routes in listing order, without a line where one was
    /// refused.
    var trails: [CuratedTrail]
    /// The refusal that left lines missing. `nil` when every line that could be
    /// drawn was.
    var outage: CuratedTrailOutage?

    init(trails: [CuratedTrail], outage: CuratedTrailOutage? = nil) {
        self.trails = trails
        self.outage = outage
    }
}

/// Where the community list's curated hikes come from. A protocol, because the
/// conformance below reaches a public API and no suite may.
nonisolated protocol CuratedTrailSourcing: Sendable {
    /// Waymarked day hikes in `area`, nearest its center first. They carry
    /// their lines when they came out of the squares or from one small Overpass
    /// request (``CuratedTrailQuery/areaRequest(in:)``), and not otherwise.
    ///
    /// Lines a listing lacks are asked for afterwards, through
    /// ``completed(_:)``, about only the rows a page has room for: a page of
    /// them is 420 KB to 1.4 MB.
    ///
    /// - Answers no rows, rather than throwing, for an area wider than
    ///   ``CuratedTrailQuery/maximumRadiusMeters``.
    /// - Returns part of an answer with its ``CuratedListing/gap`` rather than
    ///   throwing.
    /// - Keeps to `limit` in full only from the squares. An Overpass answer is
    ///   never longer than ``CuratedTrailQuery/geometryBatchLimit``.
    @concurrent
    func listings(near area: CommunitySearchArea, limit: Int) async throws -> CuratedListing

    /// The routes in `listed` with their lines filled in, in the order they
    /// were listed. A row that has its line costs no request.
    ///
    /// A route Overpass has nothing to draw for is left out. A route whose line
    /// was refused keeps its row, without the line, and the refusal is reported
    /// beside the rows.
    ///
    /// These rows are what ``trails(matching:near:limit:)`` searches
    /// afterwards.
    @concurrent
    func completed(_ listed: [CuratedTrail]) async throws -> CuratedCompletion

    /// Curated hikes whose name matches `query`: those the squares hold around
    /// `area`, then those the last area search offered.
    ///
    /// **Never a request to Overpass**: it cannot search by name without an
    /// area, and this is asked at every pause in the typing.
    ///
    /// `area` is ``CommunityQueryPolicy/titleSearchArea(for:)``, or `nil`
    /// before the map has reported one, when only the last search's rows are
    /// looked through. A search that failed leaves none, so another area's rows
    /// are never offered.
    ///
    /// A square that could not be read is said in ``CuratedListing/gap``, so
    /// that the same text can be asked again.
    @concurrent
    func trails(matching query: String, near area: CommunitySearchArea?, limit: Int) async -> CuratedListing

    /// Several routes, complete, from the caches or from Overpass. A relation
    /// that is gone or too fragmented to draw is absent from the answer:
    /// OpenStreetMap's relation ids are stable but not permanent.
    @concurrent
    func trails(of relationIDs: [Int64]) async throws -> [Int64: CuratedTrail]

    /// Routes already on this device whose pin stands in `area`, nearest first,
    /// with no request made. What a failed search draws, beside the
    /// ``CuratedTrailOutage`` that says so: nothing records which areas were
    /// listed, so this is never an area's answer.
    @concurrent
    func cachedTrails(near area: CommunitySearchArea, limit: Int) async -> [CuratedTrail]
}

nonisolated extension CuratedTrailSourcing {
    /// Nothing, for a source that keeps nothing.
    @concurrent
    func cachedTrails(near area: CommunitySearchArea, limit: Int) async -> [CuratedTrail] {
        []
    }

    /// One route, complete, or `nil` for a relation that is gone or too
    /// fragmented to draw.
    @concurrent
    func trail(of relationID: Int64) async throws -> CuratedTrail? {
        try await trails(of: [relationID])[relationID]
    }
}

nonisolated extension [CuratedTrail] {
    /// The trails whose name answers `query` by ``HikeNameMatch``'s rule, the
    /// one the squares are matched by, in their own order and no more than
    /// `limit` of them.
    func named(_ query: String, limit: Int) -> [CuratedTrail] {
        let locale = Locale.current
        let queryKey = HikeNameMatch.key(query.trimmingCharacters(in: .whitespacesAndNewlines), locale: locale)
        guard !queryKey.isEmpty, limit > 0 else { return [] }
        let matching = filter { trail in
            HikeNameMatch.rank(nameKey: HikeNameMatch.key(trail.name, locale: locale), queryKey: queryKey) != nil
        }
        return Array(matching.prefix(limit))
    }
}

/// Curated hikes from the pre-built squares, and from the public Overpass API
/// where the squares have no answer.
actor CuratedTrailSource: CuratedTrailSourcing {
    typealias Transport = @Sendable (URLRequest) async throws -> OverpassHTTPResponse

    /// How many routes are kept in memory: two pages of a wide search
    /// (``CommunityQueryPolicy/resultLimit(for:)``), about a megabyte at its
    /// fullest.
    private static let maximumCachedTrails = 100

    /// What the cache knows about one relation. An absence is cached too, or
    /// *Try Again* on a hike that can no longer be drawn would run the geometry
    /// pass on every tap.
    private enum CachedTrail {
        case trail(CuratedTrail)
        /// Asked about, and Overpass had nothing to draw.
        case absent
    }

    /// What a listing pass brought, before it is cut to a page.
    private struct ListedPage {
        /// The rows, with their lines where they came with them.
        var trails: [CuratedTrail]
        /// How many rows the page may hold: all that were asked for from the
        /// squares, one geometry pass's worth from Overpass.
        var limit: Int

        /// This page with each row that has no line replaced by the same
        /// relation as a square read it. So a part the squares answered costs
        /// no geometry request, and is drawn whether or not Overpass answers
        /// the next one.
        func drawing(from squares: [CuratedTrail]) -> Self {
            let read = Dictionary(squares.map { ($0.relationID, $0) }) { first, _ in first }
            var page = self
            page.trails = trails.map { trail in
                trail.route.isEmpty ? read[trail.relationID] ?? trail : trail
            }
            return page
        }
    }

    /// Overpass's rate-limit gate and its one busy retry, shared with every
    /// other feature that asks it anything.
    private let conversation: OverpassConversation
    /// `nil` for a launch with nowhere to keep routes, which costs requests and
    /// breaks nothing.
    private let store: CuratedTrailStore?
    /// The squares an area search asks before Overpass. `nil` for every suite's
    /// source unless it passes some, and then every search is Overpass's.
    private let cells: TrailCellLibrary?

    /// What is known about each relation in this session, least recently used
    /// first.
    ///
    /// Least recently *used*, not first inserted: a search that finds five
    /// routes here and fetches twenty would otherwise evict the five it is
    /// about to answer with.
    private var cachedTrails: OrderedDictionary<Int64, CachedTrail> = [:]

    /// What the last area search answered, for
    /// ``trails(matching:near:limit:)``.
    private var lastAnswer: [CuratedTrail] = []

    /// The area ``lastAnswer`` describes, so that a search that fails elsewhere
    /// does not leave this one's routes to be offered there.
    private var lastArea: CommunitySearchArea?

    /// - Parameters:
    ///   - directory: Where routes are kept between launches. A suite must pass one of
    ///     its own: the default is the app's `Caches`.
    ///   - retryDeadline: The launch's one Overpass deadline, which a `429` any caller
    ///     earns sets for all of them.
    init(
        endpoint: URL = OverpassRequest.defaultEndpoint,
        directory: URL? = CuratedTrailStore.defaultDirectory(),
        cells: TrailCellLibrary? = nil,
        clock: @escaping @Sendable () -> Date = { Date() },
        pause: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        },
        retryDeadline: OverpassRetryDeadline = OverpassRetryDeadline(),
        transport: Transport? = nil
    ) {
        conversation = OverpassConversation(
            subject: "a curated search",
            endpoint: endpoint,
            clock: clock,
            pause: pause,
            retryDeadline: retryDeadline,
            transport: transport
        )
        store = directory.map { CuratedTrailStore(directory: $0, clock: clock) }
        self.cells = cells
    }

    // MARK: - The cache

    /// Keeps `cached` as the most recently used, evicting the least recent past
    /// the limit.
    private func cache(_ cached: CachedTrail, for relationID: Int64) {
        cachedTrails[relationID] = cached
        touch(relationID)
        while cachedTrails.count > Self.maximumCachedTrails {
            cachedTrails.removeFirst()
        }
    }

    /// Moves `relationID` to the newest end, if the cache holds it.
    private func touch(_ relationID: Int64) {
        guard cachedTrails[relationID] != nil else { return }
        cachedTrails.move(keys: CollectionOfOne(relationID), to: cachedTrails.count)
    }

    /// Keeps routes that arrived with their lines in both caches. Saved in one
    /// call, because each ``CuratedTrailStore/save(_:)`` lists the whole
    /// directory.
    private func remember(_ trails: [CuratedTrail]) {
        for trail in trails {
            cache(.trail(trail), for: trail.relationID)
        }
        store?.save(trails)
    }

    /// Drops the last area search's rows, and leaves the caches alone.
    private func forgetLastAnswer() {
        lastAnswer = []
        lastArea = nil
    }
}

// MARK: - Searching

extension CuratedTrailSource {
    func listings(near area: CommunitySearchArea, limit: Int) async throws -> CuratedListing {
        // Before anything that can fail. The same area asked twice keeps its
        // rows.
        if lastArea != area { forgetLastAnswer() }
        let boxes = CuratedTrailQuery.searchBoxes(for: area)
        guard limit > 0, !boxes.isEmpty else {
            forgetLastAnswer()
            return CuratedListing(trails: [])
        }
        let page: ListedPage
        var gap: CuratedTrailOutage?
        let center = area.coordinate
        switch try await cells?.trails(in: boxes, nearest: center, limit: limit) ?? .uncovered {
        case .trails(let prebuilt):
            // An empty answer included: asking Overpass to confirm it would
            // bring the wait back for every search beside a lake.
            page = ListedPage(trails: prebuilt, limit: limit)

        case .partial(let prebuilt):
            // Overpass can still make it whole where it may be asked.
            do {
                page = try await askOverpass(about: area, in: boxes, limit: limit)
                    .drawing(from: prebuilt)
            } catch {
                guard let outage = CuratedTrailOutage(error) else { throw error }
                page = ListedPage(trails: prebuilt, limit: limit)
                gap = outage
            }

        case .uncovered, .unreachable:
            page = try await askOverpass(about: area, in: boxes, limit: limit)
        }
        let listed = page.trails
        // By the measure the published half is sorted by, so a merged list
        // keeps one order. Measured once a relation, never inside a comparator:
        // one Alpine box answers with over a hundred.
        let nearest = listed
            .map { (trail: $0, distance: RouteGeometry.distanceMeters(from: center, to: $0.coordinate)) }
            .min(count: page.limit) { $0.distance < $1.distance }
            .map(\.trail)
        // Only the page's. The rest of the box would evict routes somebody was
        // offered.
        remember(nearest.filter { !$0.route.isEmpty })
        lastArea = area
        return CuratedListing(trails: nearest, gap: gap)
    }

    /// The listing pass put to Overpass, or ``CuratedTrailSearchRefusal`` for
    /// an area wider than Overpass is asked about.
    private func askOverpass(
        about area: CommunitySearchArea,
        in boxes: [CuratedTrailQuery.BoundingBox],
        limit: Int
    ) async throws -> ListedPage {
        guard CuratedTrailQuery.isWithinOverpassCeiling(area),
              let request = CuratedTrailQuery.areaRequest(in: boxes)
        else { throw CuratedTrailSearchRefusal.widerThanOverpassIsAsked }
        let listed = try await conversation.fetch(
            request.query,
            awaiting: request.timeoutSeconds
        ) { body in
            try request.drawsLines
                ? CuratedTrailDecoding.trails(fromListingWithLines: body)
                : CuratedTrailDecoding.trails(fromListing: body)
        }
        return ListedPage(trails: listed, limit: min(limit, CuratedTrailQuery.geometryBatchLimit))
    }

    func completed(_ listed: [CuratedTrail]) async throws -> CuratedCompletion {
        let gathered = await gather(listed.filter(\.route.isEmpty).map(\.relationID))
        // A superseded search is neither an outage nor an answer. A pan during
        // the geometry pass arrives as `URLError(.cancelled)`, which this
        // covers.
        if let refusal = gathered.refusal, RequestCancellation.covers(refusal) {
            throw refusal
        }
        // From what the fetch answered, not from the cache, which may have
        // evicted some of it during this call.
        let answer = listed.compactMap { trail -> CuratedTrail? in
            if !trail.route.isEmpty { return trail }
            if let drawn = gathered.found[trail.relationID] { return drawn }
            // A relation with nothing to draw stays out even when the rest of
            // the page was refused.
            guard gathered.refusal != nil, !isKnownAbsent(trail.relationID) else { return nil }
            return trail
        }
        lastAnswer = answer
        return CuratedCompletion(
            trails: answer,
            outage: gathered.refusal.flatMap(CuratedTrailOutage.init)
        )
    }

    /// Whether Overpass has said, in this session, that it has nothing to draw
    /// for `relationID`.
    private func isKnownAbsent(_ relationID: Int64) -> Bool {
        if case .absent = cachedTrails[relationID] { return true }
        return false
    }

    /// `@concurrent`, because it reads every file in the cache directory, and
    /// because an actor-isolated version would not witness the requirement: the
    /// extension's `[]` would answer instead. It touches no mutable state.
    @concurrent
    func cachedTrails(near area: CommunitySearchArea, limit: Int) async -> [CuratedTrail] {
        store?.trails(near: area, limit: limit) ?? []
    }

    func trails(matching query: String, near area: CommunitySearchArea?, limit: Int) async -> CuratedListing {
        // Before the squares are read, so a search that lands meanwhile cannot
        // hand this answer another area's rows.
        let offered = lastAnswer.named(query, limit: limit)
        guard let area, let cells, limit > 0 else { return CuratedListing(trails: offered) }
        let answer: TrailCellNameAnswer
        do {
            answer = try await cells.trails(named: query, around: area, limit: limit)
        } catch {
            // Only a cancellation: the hiker typed on.
            return CuratedListing(trails: offered)
        }
        let found = answer.trails
        // In memory, so opening one asks nothing more. Not on disk: the squares
        // they came out of are kept there already.
        for trail in found {
            cache(.trail(trail), for: trail.relationID)
        }
        let foundIDs = Set(found.map(\.relationID))
        return CuratedListing(
            trails: Array((found + offered.filter { !foundIDs.contains($0.relationID) }).prefix(limit)),
            gap: answer.isMissingSquares ? .unavailable : nil
        )
    }

    func trails(of relationIDs: [Int64]) async throws -> [Int64: CuratedTrail] {
        let gathered = await gather(relationIDs)
        // Partial by contract: a refusal is thrown only when nothing was found.
        if let refusal = gathered.refusal, gathered.found.isEmpty { throw refusal }
        return gathered.found
    }

    /// Every route of `relationIDs` the caches or Overpass can produce, and the
    /// refusal that stopped the rest, which ``trails(of:)`` can swallow and
    /// ``completed(_:)`` has to report. Never throws: a cancellation comes back
    /// as the refusal.
    private func gather(
        _ relationIDs: [Int64]
    ) async -> (found: [Int64: CuratedTrail], refusal: (any Error)?) {
        var found: [Int64: CuratedTrail] = [:]
        var missing: [Int64] = []
        for relationID in relationIDs.uniqued() {
            switch cachedTrails[relationID] {
            case .trail(let trail):
                found[relationID] = trail
                touch(relationID)
            case .absent:
                touch(relationID)
            case nil:
                guard let stored = store?.trail(of: relationID) else {
                    missing.append(relationID)
                    continue
                }
                found[relationID] = stored
                cache(.trail(stored), for: relationID)
            }
        }
        guard !missing.isEmpty else { return (found, nil) }
        do {
            try conversation.checkRateLimit()
        } catch {
            return (found, error)
        }

        // ``CuratedTrailQuery/geometryQuery(ids:)`` names one batch at most and
        // drops the rest, and a map can hold more curated pins than that.
        for chunk in missing.chunks(ofCount: CuratedTrailQuery.geometryBatchLimit) {
            do {
                found.merge(try await fetch(Array(chunk))) { _, fetched in fetched }
            } catch {
                // The refusal is about the address, so the chunks after it
                // would be refused too.
                return (found, error)
            }
        }
        return (found, nil)
    }

    /// One geometry pass over `ids`, kept in both caches. Answers only what
    /// Overpass drew.
    private func fetch(_ ids: [Int64]) async throws -> [Int64: CuratedTrail] {
        guard let query = CuratedTrailQuery.geometryQuery(ids: ids) else { return [:] }
        let decoded = try await conversation.fetch(
            query,
            awaiting: CuratedTrailQuery.geometryTimeoutSeconds
        ) { body in
            try CuratedTrailDecoding.trails(fromGeometry: body)
        }
        var found: [Int64: CuratedTrail] = [:]
        // One save for all of them, as in ``remember(_:)``.
        var fetched: [CuratedTrail] = []
        for relationID in ids {
            // Not in the response: deleted, or too fragmented to assemble.
            guard let trail = decoded[relationID] else {
                // In memory only: see ``CuratedTrailStore``.
                cache(.absent, for: relationID)
                continue
            }
            found[relationID] = trail
            cache(.trail(trail), for: relationID)
            fetched.append(trail)
        }
        store?.save(fetched)
        return found
    }
}
