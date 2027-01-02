//
//  CuratedTrailSource.swift
//  OpenHikes
//
//  Where the curated hikes come from: the pre-built squares on the OpenHikes
//  tile server (``TrailCellLibrary``) where they reach, Overpass where they do
//  not, and a memory of what either answered.
//
//  The squares are asked first, because Overpass's answer is a wait. A search
//  wider than ``CuratedTrailQuery/maximumOverpassAreaSquareMeters`` is the squares'
//  alone, and fails with ``CuratedTrailSearchRefusal`` where they have no
//  answer for it.
//
//  The squares keep files of their own. Individual routes stay in memory
//  by relation so opening a row can reuse the line from the search.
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
    /// The area is wider than ``CuratedTrailQuery/maximumOverpassAreaSquareMeters``.
    case widerThanOverpassIsAsked
}

/// The routes in the order offered. Only the merged answer can say there
/// were no trails here.
nonisolated struct CuratedListing: Equatable, Sendable {
    var trails: [CuratedTrail]
    /// A gap in the squares or a refusal of the whole search.
    var notice: CuratedTrailNotice?
}

/// Where the community list's curated hikes come from. A protocol, because the
/// conformance below reaches a public API and no suite may.
nonisolated protocol CuratedTrailSourcing: Sendable {
    /// Waymarked day hikes with their lines, nearest the center first.
    /// A partial answer carries a notice. A search past the map's own
    /// ceiling returns no rows.
    @concurrent
    func listings(near area: CommunitySearchArea, limit: Int) async throws -> CuratedListing

    /// Curated hikes whose name matches `query`, from the squares around `area`
    /// alone.
    ///
    /// **Never a request to Overpass**: it cannot search by name without an
    /// area, and this is asked at every pause in the typing.
    ///
    /// `area` is ``CommunityQueryPolicy/titleSearchArea(for:)``, or `nil`
    /// before the map has reported one, when there is no square to look in.
    ///
    /// A square that could not be read is said in ``CuratedListing/notice``, so
    /// that the same text can be asked again.
    @concurrent
    func trails(matching query: String, near area: CommunitySearchArea?, limit: Int) async -> CuratedListing

    /// Keep the routes on the final page available for opening.
    @concurrent
    func remember(_ trails: ArraySlice<CuratedTrail>) async

    /// One route, complete, from memory, from the squares this device holds
    /// around `coordinate`, or from Overpass. `nil` for a relation that is gone
    /// or too fragmented to draw: OpenStreetMap's relation ids are stable but
    /// not permanent.
    ///
    /// - Parameter coordinate: Where the route's row stands
    ///   (``CuratedTrail/coordinate``), which is what its square is found by.
    @concurrent
    func trail(of relationID: Int64, at coordinate: CLLocationCoordinate2D) async throws -> CuratedTrail?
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
    /// *Try Again* on a hike that can no longer be drawn would ask Overpass
    /// on every tap.
    private enum CachedTrail {
        case trail(CuratedTrail)
        /// Asked about, and Overpass had nothing to draw.
        case absent
    }

    /// Overpass's rate-limit gate and its one busy retry, shared with every
    /// other feature that asks it anything.
    private let conversation: OverpassConversation
    /// The squares an area search asks before Overpass. `nil` for every suite's
    /// source unless it passes some, and then every search is Overpass's.
    private let cells: TrailCellLibrary?

    /// What is known about each relation in this session, least recently used
    /// first.
    private var cachedTrails: OrderedDictionary<Int64, CachedTrail> = [:]

    /// - Parameter retryDeadline: The launch's one Overpass deadline, which a
    ///   `429` any caller earns sets for all of them.
    init(
        endpoint: URL = OverpassRequest.defaultEndpoint,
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

    /// Moves `relationID` to the newest end.
    private func touch(_ relationID: Int64) {
        cachedTrails.move(keys: CollectionOfOne(relationID), to: cachedTrails.count)
    }

    func remember(_ trails: ArraySlice<CuratedTrail>) {
        for trail in trails {
            cache(.trail(trail), for: trail.relationID)
        }
    }
}

// MARK: - Searching

extension CuratedTrailSource {
    func listings(near area: CommunitySearchArea, limit: Int) async throws -> CuratedListing {
        let boxes = CuratedTrailQuery.searchBoxes(for: area)
        guard limit > 0, !boxes.isEmpty else { return CuratedListing(trails: []) }
        let listed: [CuratedTrail]
        var notice: CuratedTrailNotice?
        let center = area.coordinate
        switch try await cells?.trails(in: boxes, nearest: center, limit: limit) ?? .uncovered {
        case .trails(let prebuilt):
            // An empty answer included: asking Overpass to confirm it would
            // bring the wait back for every search beside a lake.
            listed = prebuilt

        case .partial(let prebuilt):
            // Overpass can still make it whole where it may be asked.
            do {
                listed = try await askOverpass(in: boxes)
            } catch {
                guard let outage = CuratedTrailOutage(error) else { throw error }
                listed = prebuilt
                notice = .incomplete(outage)
            }

        case .uncovered, .unreachable:
            listed = try await askOverpass(in: boxes)
        }
        // By the measure the published half is sorted by, so a merged list
        // keeps one order. Measured once a relation, never inside a comparator:
        // one Alpine box answers with over a hundred.
        let nearest = listed
            .map { (trail: $0, distance: RouteGeometry.distanceMeters(from: center, to: $0.coordinate)) }
            .min(count: limit) { $0.distance < $1.distance }
            .map(\.trail)
        // Only the page's. The rest of the box would evict routes somebody was
        // offered.
        remember(nearest[...])
        return CuratedListing(trails: nearest, notice: notice)
    }

    private func askOverpass(in boxes: [GridBox]) async throws -> [CuratedTrail] {
        guard let query = CuratedTrailQuery.listingWithLinesQuery(in: boxes) else {
            throw CuratedTrailSearchRefusal.widerThanOverpassIsAsked
        }
        return try await conversation.fetch(query, awaiting: CuratedTrailQuery.geometryTimeoutSeconds) { body in
            try CuratedTrailDecoding.trails(fromListingWithLines: body)
        }
    }

    func trails(matching query: String, near area: CommunitySearchArea?, limit: Int) async -> CuratedListing {
        // The one error is a cancellation: the hiker typed on.
        guard let area, let cells,
              let answer = try? await cells.trails(named: query, around: area, limit: limit)
        else { return CuratedListing(trails: []) }
        remember(answer.trails[...])
        return CuratedListing(
            trails: answer.trails,
            notice: answer.isMissingSquares ? .incomplete(.unavailable) : nil
        )
    }

    func trail(of relationID: Int64, at coordinate: CLLocationCoordinate2D) async throws -> CuratedTrail? {
        if let cached = cachedTrails[relationID] {
            touch(relationID)
            switch cached {
            case .trail(let trail): return trail
            case .absent: return nil
            }
        }
        if let held = await cells?.heldTrail(relationID, at: coordinate) {
            cache(.trail(held), for: relationID)
            return held
        }
        let trail = try await conversation.fetch(
            CuratedTrailQuery.geometryQuery(id: relationID),
            awaiting: CuratedTrailQuery.geometryTimeoutSeconds
        ) { body in
            try CuratedTrailDecoding.trails(fromGeometry: body)[relationID]
        }
        cache(trail.map(CachedTrail.trail) ?? .absent, for: relationID)
        return trail
    }
}
