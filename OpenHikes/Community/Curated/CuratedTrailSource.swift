//
//  CuratedTrailSource.swift
//  OpenHikes
//
//  Where the curated hikes come from: the pre-built squares on the OpenHikes
//  tile server (``SquareArchiveServer``) where they reach, Overpass where
//  they do not — one request for the map most searches cover and two for a
//  wide one — and a memory of what either answered.
//
//  **The squares are asked first, because Overpass's answer is a wait.** See
//  ``TrailCellGrid`` for the measurement and ``TrailCellLibrary`` for what the
//  squares can and cannot say. What they hand back is what a small search's
//  one Overpass request hands back — day hikes in the area, each with its
//  line — chosen already: the nearest of them, no more than were asked for.
//  So everything below the first request is unchanged by which of the two
//  made it: the same nearest rows, kept in the same caches, opened and drawn
//  without asking again.
//
//  **A search wider than Overpass is asked about is the squares' alone.** They
//  reach two and a half times as far as it does — see
//  ``CuratedTrailQuery/maximumRadiusMeters`` — and where they have no answer
//  for such a search it fails, with ``CuratedTrailSearchRefusal``, rather than
//  put the box the old ceiling was drawn to keep away from Overpass in its
//  queue.
//
//  An actor for the reason ``OverpassTrailGraphProvider`` is one — it owns
//  mutable state that arrives from concurrent requests. It still takes the
//  same three seams a suite drives it through — an injectable transport, an
//  injectable clock, an injectable pause, and nothing static, see *Deliberate
//  test seams* in the repository instructions — but it no longer *holds* them:
//  they are handed to ``OverpassConversation``, which is where the rate-limit
//  gate and the one busy retry moved when a second feature needed the same
//  manners. What is left here is the queries and the memory of what they
//  answered.
//
//  ## Why the cache is keyed by relation, and why there are two of them
//
//  ``OverpassTrailGraphProvider``'s z12-tile files are the right shape for its
//  question and the wrong shape for this one. A z12 tile is 6.9 km across at
//  47°N, and a community search can be eighty kilometres across, which is
//  well over a hundred tiles — against a cache that holds 64 files. One pan
//  would evict the lot.
//
//  So the unit here is the **relation**, which is what is actually re-asked
//  for: panning back to an area, or opening a hike whose line the list already
//  fetched. Those are hits, and they are the two that happen. A small search
//  brings its lines with its list whether they are here or not — the trade
//  ``CuratedTrailQuery/areaRequest(in:)`` makes — so what the cache saves there
//  is everything after the list: the lines the map draws and the hike opened.
//
//  The memory cache below is the first of the two, and it answers within a
//  session. ``CuratedTrailStore`` is the second and answers across launches —
//  see that file for why the bargain changed, which is that a miss against a
//  volunteer-run API is priced in `429`s rather than in round trips. Reads go
//  memory, then disk, then Overpass; a fetch writes both. The memory one stays
//  because it is what keeps a browse from touching the file system on every
//  pin, and because it is the only one that can hold ``CachedTrail/absent``.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OrderedCollections

/// Why a search the pre-built squares could not answer was not put to
/// Overpass instead.
///
/// Thrown rather than answered as `[]`, because an empty answer is a claim:
/// *no waymarked day hikes here* is a sentence the caption under *Search this
/// area* says in as many words. This is the other one, and
/// ``CuratedTrailOutage/init(_:)`` reads it as it reads anything that is not
/// Overpass speaking: the trails could not be had, and
/// ``MergedCommunityTransport`` draws what the device already holds beside
/// that.
nonisolated enum CuratedTrailSearchRefusal: Error, Equatable {
    /// The area is wider than ``CuratedTrailQuery/maximumOverpassRadiusMeters``.
    case widerThanOverpassIsAsked
}

/// What a listing pass came back with.
///
/// A type rather than an array for the reason ``CuratedCompletion`` is one:
/// rows can be the whole of an area's answer or only part of it, and the
/// caption under *Search this area* is the one that has to say which — see
/// ``CuratedTrailOutcome/partial(_:)``.
nonisolated struct CuratedListing: Equatable, Sendable {
    /// The listed routes, nearest the area's middle first.
    var trails: [CuratedTrail]
    /// Why routes of the area may be missing, when only part of it could be
    /// answered: the pre-built squares this device could read gave
    /// ``trails``, and nothing could answer for the rest — see
    /// ``TrailCellAnswer/partial(_:)``. `nil` when the rows are the whole
    /// answer.
    var gap: CuratedTrailOutage?

    init(trails: [CuratedTrail], gap: CuratedTrailOutage? = nil) {
        self.trails = trails
        self.gap = gap
    }
}

/// What a geometry pass came back with.
///
/// A type rather than an array because *a line is missing* has two meanings
/// and only one of them is a reason to drop the row — see
/// ``CuratedTrailSourcing/completed(_:)``. The rows and the refusal travel
/// together for the reason ``CommunityNearbyAnswer``'s two fields do: a caller
/// that reads only the first draws exactly what it drew before, and the
/// caption under *Search this area* is the second one's whole audience.
nonisolated struct CuratedCompletion: Equatable, Sendable {
    /// The listed routes in listing order — drawn where a line arrived, and
    /// lineless where one was refused.
    var trails: [CuratedTrail]
    /// Why a line is missing, when the reason is a refusal rather than a route
    /// with nothing to draw. `nil` when every line that could be drawn was.
    var outage: CuratedTrailOutage?

    init(trails: [CuratedTrail], outage: CuratedTrailOutage? = nil) {
        self.trails = trails
        self.outage = outage
    }
}

/// Where the community list's curated hikes come from.
///
/// A protocol for the same reason ``CommunityTransporting`` is one: the
/// conformance below reaches a volunteer-run public API, and no suite may.
nonisolated protocol CuratedTrailSourcing: Sendable {
    /// Waymarked day hikes in `area`, nearest its centre first — **with their
    /// lines when they came out of the pre-built squares, or the area was
    /// small enough to ask Overpass for both at once**, and without them when
    /// neither was so.
    ///
    /// The first half of a search, and for the squares and for a small area
    /// the whole of it: see ``TrailCellLibrary`` and
    /// ``CuratedTrailQuery/areaRequest(in:)``. A caller cannot know how many
    /// curated rows it has room for until the published half has answered —
    /// see ``MergedCommunityTransport``, where the limit is spent on CloudKit
    /// first — so lines are only *asked* for afterwards, through
    /// ``completed(_:)``, about the rows that fit: a wide search's geometry
    /// pass is 420 KB to 1.4 MB a page, and fetching it for rows that are then
    /// discarded would be the single most expensive mistake this feature could
    /// make. A small search's lines have already arrived by then, and cost
    /// less than a second turn in Overpass's queue would; ``completed(_:)``
    /// keeps them without asking.
    ///
    /// Answers no rows rather than throwing for an area too wide to ask
    /// about — see ``CuratedTrailQuery/maximumRadiusMeters``. That is an
    /// answer: the hiker is looking at half a continent, where a list of
    /// village loops is not what they asked for.
    ///
    /// **Part of an answer is returned, with its gap, rather than thrown.**
    /// Where the squares could read only some of the area and Overpass could
    /// not be asked or did not answer, the rows are those the squares that
    /// were read hold, and ``CuratedListing/gap`` says why the rest are
    /// missing. Over ground the hiker downloaded, with no signal, those are
    /// the download's day hikes; throwing would have drawn only what earlier
    /// searches kept in their place.
    ///
    /// **`limit` is honoured in full only by the squares.** Their rows come
    /// with their lines, so a page of them is as long as the caller asks. An
    /// Overpass answer is still no longer than
    /// ``CuratedTrailQuery/geometryBatchLimit``, which is what one geometry
    /// pass draws.
    @concurrent
    func listings(near area: CommunitySearchArea, limit: Int) async throws -> CuratedListing

    /// The routes in `listed` with their lines filled in, and what happened to
    /// the ones without.
    ///
    /// **Partial by contract**, and the listing order is preserved: it is
    /// nearest first, which is the whole answer to the question the hiker
    /// asked. A row that arrived with its line — a small search's — is kept as
    /// it came and costs no request.
    ///
    /// A line can be missing for two reasons and they are not the same thing,
    /// which is what ``CuratedCompletion`` exists to say. A route whose ways
    /// could not be assembled into one walkable line — deleted, or too
    /// fragmented to draw — is *absent*, permanently, rather than present as a
    /// name with a blank where its distance should be; see
    /// ``CuratedTrailDecoding/minimumConnectedShare``. A route whose line was
    /// **refused** is a different case: this minute's weather on a
    /// volunteer-run API, about a row the listing pass already paid for. That
    /// one is kept, without its line, and the refusal is reported beside it.
    ///
    /// This is also what ``trails(matching:near:limit:)`` later searches, because
    /// these are the rows that were actually offered.
    @concurrent
    func completed(_ listed: [CuratedTrail]) async throws -> CuratedCompletion

    /// Curated hikes whose name matches `query`: those the last area search
    /// offered, and those the pre-built squares hold around `area`.
    ///
    /// **Never a request to Overpass.** Overpass has no index to search the
    /// world by name — every query is bounded by an area — and this is asked
    /// at every pause in the typing, against a volunteer-run API with a few
    /// slots per address. What can answer is the question the hiker is asking
    /// while looking at a map: which of the trails around here is called
    /// this. The last area search's rows are in hand, and the squares are
    /// files on the tile server, read by square and kept on the device, so a
    /// name typed over ground searched before costs no request at all.
    ///
    /// `area` is the part of the map the name is looked for in — see
    /// ``CommunityQueryPolicy/titleSearchArea(for:)`` — and `nil` before the
    /// map has reported one, when the last area search's rows are the whole
    /// answer. The squares' matches lead, since they are about the map on
    /// screen, and a row of both is the squares', which carries its line.
    ///
    /// **A square that could not be read is said, not thrown.** The matches
    /// of the squares that were read are the rows, and the listing's
    /// ``CuratedListing/gap`` says one was missed, so the field can ask the
    /// same text again: a successful answer would otherwise be one it
    /// already has — see ``CommunityBrowser/search(matching:)``.
    ///
    /// *The last searched area* is meant strictly: an area whose search failed
    /// or was never completed has no rows here, so a hiker who has panned to
    /// Scotland is never offered the Alps from it.
    @concurrent
    func trails(matching query: String, near area: CommunitySearchArea?, limit: Int) async -> CuratedListing

    /// Several routes, complete, from the cache or from Overpass.
    ///
    /// Plural because the callers are plural — a map full of curated pins asks
    /// about every line at once — and one request for twenty-five relations is
    /// what the geometry pass is shaped for. Absent from the answer for a
    /// relation that is gone or too fragmented to draw; an OSM relation id is
    /// stable but not permanent, so routes are split, merged and deleted.
    @concurrent
    func trails(of relationIDs: [Int64]) async throws -> [Int64: CuratedTrail]

    /// Routes already on this device whose pin stands in `area`, nearest
    /// first, asking nothing of Overpass.
    ///
    /// **What a refused search draws instead of nothing.** It makes no claim
    /// to be the area's trails — nothing records which areas have been listed
    /// — so it is only ever used where the alternative is an empty half and
    /// the hiker has already been told the half is degraded: see
    /// ``MergedCommunityTransport`` and ``CuratedTrailOutage``.
    ///
    /// Never throws. A cache with nothing in it is an answer, and this is
    /// reached on a path where something has already failed.
    @concurrent
    func cachedTrails(near area: CommunitySearchArea, limit: Int) async -> [CuratedTrail]
}

nonisolated extension CuratedTrailSourcing {
    /// Nothing, for a source that keeps nothing.
    ///
    /// A default rather than a requirement every conformance restates: the
    /// stand-ins a suite or a UI scenario runs against reach no network, so
    /// there is nothing for them to have failed to reach and nothing for them
    /// to fall back to.
    @concurrent
    func cachedTrails(near area: CommunitySearchArea, limit: Int) async -> [CuratedTrail] {
        []
    }

    /// One route, complete, from the cache or from Overpass.
    ///
    /// `nil` for a relation that is gone or too fragmented to draw. Spelled
    /// once here rather than by every conformance, because it is
    /// ``trails(of:)`` asked about one thing.
    @concurrent
    func trail(of relationID: Int64) async throws -> CuratedTrail? {
        try await trails(of: [relationID])[relationID]
    }
}

nonisolated extension [CuratedTrail] {
    /// The trails whose name holds `query`, by ``HikeNameMatch``'s folding —
    /// case, diacritics and width aside, and the space around the query — in
    /// their own order and no more than `limit` of them: the local half of
    /// ``CuratedTrailSourcing/trails(matching:near:limit:)``, over whatever
    /// rows a source has in hand — the real one's last answer, or a seeded
    /// scenario's — so the two are matched by the same rule, and by the rule
    /// the squares are matched by.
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

    /// How many routes are kept in memory.
    ///
    /// Four pages of an ordinary search's results, and two of a wide one's —
    /// see ``CommunityQueryPolicy/resultLimit(for:)``. Enough that panning
    /// back and forth across two or three areas is free, small enough that a
    /// long browse cannot grow without bound — a line is a few hundred
    /// points, so this is on the order of a megabyte at its fullest.
    private static let maximumCachedTrails = 100

    /// What the cache knows about one relation.
    ///
    /// Absence is a cached answer rather than a missing one, because it is an
    /// answer Overpass gave and it does not change while the app is running:
    /// a relation that is gone is gone, and one too fragmented to assemble is
    /// too fragmented every time. Without this, the *Try Again* on a hike that
    /// can no longer be drawn re-runs the whole geometry pass on every tap.
    private enum CachedTrail {
        case trail(CuratedTrail)
        /// Asked about, and Overpass had nothing to draw.
        case absent
    }

    /// What a listing pass brought, before it is cut to a page.
    private struct ListedPage {
        /// The rows, with their lines where they came with them: always from
        /// the squares, and from Overpass when the area was small enough to
        /// ask for both.
        var trails: [CuratedTrail]
        /// How many rows the page may hold: all that were asked for when the
        /// squares answer, and one geometry pass's worth when Overpass does.
        var limit: Int

        /// This page with each row that came without its line replaced by
        /// the same relation as a square read it, line and all.
        ///
        /// What a search the squares answered in part keeps of that part when
        /// Overpass answers without lines. Those rows' lines are in hand, so
        /// they cost no geometry request and are drawn, and opened, whether
        /// or not Overpass answers the next one. A whole answer from the
        /// squares is drawn from them on the same terms.
        func drawing(from squares: [CuratedTrail]) -> Self {
            let read = Dictionary(squares.map { ($0.relationID, $0) }) { first, _ in first }
            var page = self
            page.trails = trails.map { trail in
                trail.route.isEmpty ? read[trail.relationID] ?? trail : trail
            }
            return page
        }
    }

    /// The gate in front of the endpoint, and the one retry a busy answer
    /// gets — shared with every other feature that asks Overpass anything.
    /// See ``OverpassConversation``, which is where the three seams this type
    /// used to hold itself (a transport, a clock, a pause) now live.
    private let conversation: OverpassConversation
    /// The routes this device already has, across launches. `nil` for a launch
    /// with nowhere to put them — a directory that cannot be created is a
    /// cache that is simply absent, which costs round trips and breaks
    /// nothing.
    private let store: CuratedTrailStore?
    /// The pre-built squares an area search asks before it asks Overpass.
    ///
    /// `nil` for a source that has none, which is every suite's unless it
    /// passes one, and then every search is Overpass's as it always was. The
    /// composition root hands the real one over: see
    /// ``OpenHikesModel/makeCommunityTransport(retryDeadline:)``.
    private let cells: TrailCellLibrary?

    /// What is known about each relation *this session*, with an eviction
    /// order whose oldest end is the **least recently used** rather than the
    /// first inserted.
    ///
    /// In front of ``store``, not instead of it: an eviction here costs a file
    /// read rather than a round trip.
    ///
    /// Least recently used and not first inserted, because the two differ
    /// exactly where it matters. A search that lists twenty-five routes of
    /// which five are cached and twenty are not caches the twenty, evicts the
    /// twenty oldest — which under insertion order includes those five, the
    /// ones being looked at right now — and the search answers with twenty
    /// rows where it listed twenty-five, saying nothing about the five it
    /// dropped. Touching an entry on every read is what keeps the rows a
    /// hiker is looking at out of the eviction window.
    ///
    /// One ``OrderedDictionary`` rather than a dictionary beside an array of
    /// keys, which is what this was and which is two structures that can
    /// disagree — a `removeValue` without its matching `remove(at:)` leaves
    /// the order naming a relation the cache no longer holds. The order *is*
    /// the storage here: the oldest end is `first`, ``touch(_:)`` is a move to
    /// the back rather than a linear scan, and eviction is `removeFirst()`.
    /// ``WeatherRequestState`` keeps its own recency list exactly this way.
    private var cachedTrails: OrderedDictionary<Int64, CachedTrail> = [:]

    /// What the last area search answered, for ``trails(matching:near:limit:)``.
    private var lastAnswer: [CuratedTrail] = []

    /// The area ``lastAnswer`` describes.
    ///
    /// Held so a stale answer can be recognised as one. Without it a search
    /// whose Overpass half failed — a `429`, or an area past
    /// ``CuratedTrailQuery/maximumRadiusMeters`` — leaves the *previous*
    /// area's routes standing, and the hiker who has panned from Berchtesgaden
    /// to Scotland and typed a name gets Alpine trails pinned hundreds of
    /// kilometres off the map they are looking at.
    private var lastArea: CommunitySearchArea?

    /// - Parameters:
    ///   - directory: Where downloaded routes are kept between launches. A
    ///     suite passes one of its own — see *Deliberate test seams* in the
    ///     repository instructions — and must, since the default is the app's
    ///     own `Caches`.
    ///   - retryDeadline: The launch's one Overpass deadline, which a `429`
    ///     any caller earns sets for all of them. See
    ///     ``OverpassRetryDeadline``.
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

    /// Writes `cached` down and marks it the most recently used, evicting the
    /// least recent ones if that puts the cache over its limit.
    ///
    /// Two separate things, said separately: the value is written where it
    /// sits, and *then* moved to the back. A key not seen before is appended
    /// by the subscript, so the move that follows finds it already last and
    /// does nothing.
    private func cache(_ cached: CachedTrail, for relationID: Int64) {
        cachedTrails[relationID] = cached
        touch(relationID)
        while cachedTrails.count > Self.maximumCachedTrails {
            cachedTrails.removeFirst()
        }
    }

    /// Moves `relationID` to the newest end of the eviction order.
    ///
    /// Silent about a relation the cache does not hold, because the callers
    /// are reads: ``trails(of:)`` touches what it found, and there is nothing
    /// to reorder for what it did not.
    private func touch(_ relationID: Int64) {
        guard cachedTrails[relationID] != nil else { return }
        cachedTrails.move(keys: CollectionOfOne(relationID), to: cachedTrails.count)
    }

    /// Keeps routes that arrived with their lines in both caches — memory,
    /// and the disk behind it — the way a geometry pass keeps its own.
    ///
    /// Written once at the end for the reason ``fetch(_:)`` collects before it
    /// writes: a per-route save re-enumerates the cache directory per route.
    private func remember(_ trails: [CuratedTrail]) {
        for trail in trails {
            cache(.trail(trail), for: trail.relationID)
        }
        store?.save(trails)
    }

    /// Drops the memory of what the last area search answered.
    ///
    /// The cache is untouched: those routes are still true, and re-listing
    /// them should still be free. What is thrown away is only the claim that
    /// they describe *around here*.
    private func forgetLastAnswer() {
        lastAnswer = []
        lastArea = nil
    }
}

// MARK: - Searching

extension CuratedTrailSource {
    func listings(near area: CommunitySearchArea, limit: Int) async throws -> CuratedListing {
        // Cleared before anything that can fail, so every path out of here
        // except a completed search leaves nothing behind for
        // ``trails(matching:near:limit:)`` to answer a different area with. The
        // same area asked twice keeps its rows: that is a refresh, not a move.
        if lastArea != area { forgetLastAnswer() }
        let boxes = CuratedTrailQuery.searchBoxes(for: area)
        guard limit > 0, !boxes.isEmpty else {
            forgetLastAnswer()
            return CuratedListing(trails: [])
        }
        let page: ListedPage
        // Why the page is only part of the area's answer, when it is.
        var gap: CuratedTrailOutage?
        // The squares first. A source with none is one whose squares do not
        // reach anywhere, which is the same thing to a search.
        let center = area.coordinate
        switch try await cells?.trails(in: boxes, nearest: center, limit: limit) ?? .uncovered {
        case .trails(let prebuilt):
            // A complete answer, an empty one included: no waymarked day
            // hikes there is something the squares can say, and asking
            // Overpass to confirm it would bring the wait back for every
            // search beside a lake.
            page = ListedPage(trails: prebuilt, limit: limit)

        case .partial(let prebuilt):
            // Part of an answer, which Overpass can still make whole where it
            // may be asked, keeping the lines the part already has. Where it
            // may not, or does not answer, the part is what there is to draw,
            // and the gap is said beside it: see
            // ``CuratedTrailSourcing/listings(near:limit:)``.
            do {
                page = try await askOverpass(about: area, in: boxes, limit: limit)
                    .drawing(from: prebuilt)
            } catch {
                guard let outage = CuratedTrailOutage(error) else { throw error }
                page = ListedPage(trails: prebuilt, limit: limit)
                gap = outage
            }

        case .uncovered, .unreachable:
            // No answer, so the question goes where it always went.
            page = try await askOverpass(about: area, in: boxes, limit: limit)
        }
        let listed = page.trails
        // Nearest first, by the same measure the published half is sorted by,
        // so a merged list is ordered by one rule rather than by two that
        // happen to agree near the centre.
        //
        // Measured once per relation and then ordered, rather than measured
        // inside a comparator: a full sort with a haversine on both sides runs
        // the trigonometry about fourteen hundred times over the hundred-odd
        // relations one Alpine box answers with, to keep twenty-five of them.
        // `min(count:)` is the shape ``OverpassCache/trim(_:keeping:at:)`` already uses
        // for the same question — *the k smallest, in order* — and it is what
        // `sorted().prefix()` was spelling the long way.
        //
        // The squares' page arrives chosen by this measure and in this order
        // — see ``TrailCellLibrary`` — so for it this keeps every row where
        // it was.
        let nearest = listed
            .map { (trail: $0, distance: RouteGeometry.distanceMeters(from: center, to: $0.coordinate)) }
            .min(count: page.limit) { $0.distance < $1.distance }
            .map(\.trail)
        // The lines the page came with, a small search's or the squares',
        // kept the way a geometry pass keeps its own, so drawing one of these
        // rows or opening it asks nothing more. Only the page's: the rest of
        // the box was measured and thrown away, and a cache full of routes
        // nobody was offered would evict the ones somebody was.
        remember(nearest.filter { !$0.route.isEmpty })
        lastArea = area
        return CuratedListing(trails: nearest, gap: gap)
    }

    /// The listing pass put to Overpass — unless the area is wider than
    /// Overpass is asked about, and then it fails here: see
    /// ``CuratedTrailSearchRefusal``.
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

    /// Fills in each listed route's line, keeping a row whose line was refused
    /// and dropping one that has none to draw.
    ///
    /// **The two are not the same thing, and a search used to lose both.** A
    /// route that cannot be assembled into one walkable line has nothing to
    /// offer a hiker: its length *is* its line's length, so the row would be a
    /// name and a blank for ever, and it stays out. A route whose geometry
    /// pass was *refused* is a row the listing pass already paid a slot for,
    /// about a trail that is really there — Overpass allows a handful of slots
    /// per address and a wide search spends two of them, so a refusal on the
    /// second is an ordinary afternoon rather than an exotic one. Throwing
    /// that page away meant a hiker who had just spent a search got an empty
    /// list; keeping it means they get the names, the pins and what the
    /// signpost says, and the line arrives when they open one — see
    /// ``MergedCommunityTransport/detail(for:downloadingInto:)``, which
    /// fetches the geometry of the one route being opened.
    ///
    /// What comes back is what ``trails(matching:near:limit:)`` then searches,
    /// lineless rows included: they were offered, so they are findable.
    func completed(_ listed: [CuratedTrail]) async throws -> CuratedCompletion {
        // Only the rows that came without a line. A small search's arrived
        // with theirs, so a page of them gathers nothing and costs no request.
        let gathered = await gather(listed.filter(\.route.isEmpty).map(\.relationID))
        // A superseded search is not an outage and must not be reported as
        // one — see ``CuratedTrailOutage/init(_:)``. It is also not an answer,
        // so it leaves the way it arrived rather than as a page of lineless
        // rows nobody is waiting for. Both spellings of a cancellation count:
        // one cancelled on the wire arrives as `URLError(.cancelled)`, and
        // that is the one a pan mid-geometry actually produces.
        if let refusal = gathered.refusal, RequestCancellation.covers(refusal) {
            throw refusal
        }
        // Built from what the fetch answered rather than read back out of the
        // cache, so eviction during this very call cannot quietly shorten the
        // list the hiker is looking at.
        let answer = listed.compactMap { trail -> CuratedTrail? in
            if !trail.route.isEmpty { return trail }
            if let drawn = gathered.found[trail.relationID] { return drawn }
            // No line, so which of the two is it? A relation Overpass has
            // already said it has nothing to draw for is the permanent one and
            // stays out even here — the refusal is about the rest of the page,
            // not about this route, and a row that could never be drawn is no
            // better for being kept.
            guard gathered.refusal != nil, !isKnownAbsent(trail.relationID) else { return nil }
            return trail
        }
        lastAnswer = answer
        return CuratedCompletion(
            trails: answer,
            outage: gathered.refusal.flatMap(CuratedTrailOutage.init)
        )
    }

    /// Whether the cache holds *Overpass has nothing to draw for this* about
    /// `relationID`.
    ///
    /// Only the in-memory cache can hold that answer — see ``CachedTrail`` —
    /// so this is a miss for a relation nobody has asked about this session,
    /// which is the right answer: unknown is not the same as undrawable, and
    /// only the latter keeps a row off the list.
    private func isKnownAbsent(_ relationID: Int64) -> Bool {
        if case .absent = cachedTrails[relationID] { return true }
        return false
    }

    /// `@concurrent` rather than actor-isolated like everything around it, and
    /// for two reasons that agree. It reads every file in the cache directory,
    /// which is not work to do on the executor a search is waiting on — and it
    /// is what the requirement asks for, so an actor-isolated version would be
    /// witnessed by the protocol extension's `[]` instead and this would
    /// quietly never run. It touches none of the actor's mutable state —
    /// ``store`` is a `let` — and the files it reads tolerate the actor
    /// writing them meanwhile; see ``CuratedTrailStore``.
    @concurrent
    func cachedTrails(near area: CommunitySearchArea, limit: Int) async -> [CuratedTrail] {
        store?.trails(near: area, limit: limit) ?? []
    }

    func trails(matching query: String, near area: CommunitySearchArea?, limit: Int) async -> CuratedListing {
        // Read before the squares are, so a search that lands meanwhile
        // cannot hand this answer rows from an area it was not about.
        let offered = lastAnswer.named(query, limit: limit)
        guard let area, let cells, limit > 0 else { return CuratedListing(trails: offered) }
        let answer: TrailCellNameAnswer
        do {
            answer = try await cells.trails(named: query, around: area, limit: limit)
        } catch {
            // Only a cancellation: the hiker typed on, and nothing waits for
            // this answer.
            return CuratedListing(trails: offered)
        }
        let found = answer.trails
        // In memory, so the one the hiker opens draws its line and asks
        // nothing more. Not on disk: a match is a name in a list rather than
        // a route anybody looked at, and the squares it came out of are kept
        // there already.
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
        // Partial rather than nothing, when there is something to be partial
        // with. A geometry pass refused after the listing pass got through
        // would otherwise throw away every line this device already had — and
        // this is partial by contract, so a short answer is one its callers
        // already know how to draw. Only an answer with nothing in it at all
        // has the refusal as its whole content.
        if let refusal = gathered.refusal, gathered.found.isEmpty { throw refusal }
        return gathered.found
    }

    /// Every route of `relationIDs` this device or Overpass can produce, and
    /// the refusal that stopped the rest.
    ///
    /// Split from ``trails(of:)`` because the two callers need different
    /// halves of the same work and one of them cannot be told by a `throw`.
    /// `trails(of:)` answers *the lines*, and a refusal it can be partial
    /// about is one it swallows; ``completed(_:)`` answers *the rows*, and
    /// there the difference between a line that is missing because Overpass
    /// refused and one missing because there is nothing to draw decides
    /// whether the hiker sees the row at all. A swallowed refusal took that
    /// decision away from it, and the page went with it.
    ///
    /// Never throws, cancellation included: a cancelled fetch is carried out
    /// as the refusal, and the callers decide what it means to them.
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
                // Disk before the network, and promoted into memory on the way
                // past so a map full of pins reads each file once. A stored
                // route is not re-stated as `.absent` when it is missing —
                // that is what the request below is for.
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
            try await conversation.checkRateLimit()
        } catch {
            return (found, error)
        }

        // Chunked because ``CuratedTrailQuery/geometryQuery(ids:)`` answers
        // about at most a batch at a time and drops the rest silently, and a
        // map can hold more curated pins than one batch holds routes.
        for chunk in missing.chunks(ofCount: CuratedTrailQuery.geometryBatchLimit) {
            do {
                found.merge(try await fetch(Array(chunk))) { _, fetched in fetched }
            } catch {
                // A second chunk refused keeps the first one's lines, and
                // stops: the refusal is about the address rather than about
                // the chunk, so the ones after it would be refused too.
                return (found, error)
            }
        }
        return (found, nil)
    }

    /// One geometry pass over `ids`, cached in memory and written to disk.
    ///
    /// Split from ``trails(of:)`` so that the loop above is about *what a
    /// refusal costs* and this is about what one answer holds. Answers only
    /// what Overpass drew, which is what keeps the caller's own dictionary
    /// built from the fetch rather than read back out of a cache this may
    /// already have evicted from.
    private func fetch(_ ids: [Int64]) async throws -> [Int64: CuratedTrail] {
        guard let query = CuratedTrailQuery.geometryQuery(ids: ids) else { return [:] }
        let decoded = try await conversation.fetch(
            query,
            awaiting: CuratedTrailQuery.geometryTimeoutSeconds
        ) { body in
            try CuratedTrailDecoding.trails(fromGeometry: body)
        }
        var found: [Int64: CuratedTrail] = [:]
        // Collected and written once at the end rather than one at a time: a
        // per-route write re-enumerates the cache directory per route — see
        // ``CuratedTrailStore/save(_:)-([CuratedTrail])``.
        var fetched: [CuratedTrail] = []
        for relationID in ids {
            // An id the response did not carry is one Overpass has nothing to
            // draw for — deleted, or too fragmented to assemble. That is an
            // answer, and it is cached as one.
            guard let trail = decoded[relationID] else {
                // In memory only, deliberately: see ``CuratedTrailStore`` on
                // why *nothing here* is not a thing to write down for thirty
                // days.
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
