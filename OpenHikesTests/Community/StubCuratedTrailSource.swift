//
//  StubCuratedTrailSource.swift
//  OpenHikesTests
//
//  What the curated half of the community list answers instead of Overpass, a
//  volunteer-run public API that no suite may reach.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization

/// Behind a `Mutex` and not an actor, as ``StubCommunityTransport`` is.
final class StubCuratedTrailSource: CuratedTrailSourcing, @unchecked Sendable {
    struct Recording: Sendable {
        var areaRequests: [(area: CommunitySearchArea, limit: Int)] = []
        var titleQueries: [String] = []
        /// `nil` where the map had reported no area.
        var titleAreas: [CommunitySearchArea?] = []
        /// The relations each lookup asked about, in order.
        var trailRequests: [Int64] = []
        /// How many routes each geometry pass was asked to complete.
        var completionSizes: [Int] = []

        /// The areas this device's own routes were read for. Not part of
        /// ``isQuiet``, because that asks Overpass nothing.
        var cacheReads: [CommunitySearchArea] = []

        /// Whether this source was asked nothing but its own cache, which a
        /// published-only path has to leave true.
        var isQuiet: Bool {
            areaRequests.isEmpty && titleQueries.isEmpty && trailRequests.isEmpty
                && completionSizes.isEmpty
        }
    }

    /// What an area search answers. A failure is Overpass refusing.
    var nearbyResult: Result<[CuratedTrail], TrailGraphProviderError> = .success([])

    /// Why a successful area search is only part of the area's answer, or `nil`
    /// for a whole one. See ``CuratedListing/gap``.
    var listingGap: CuratedTrailOutage?

    /// What the geometry pass does. Armed apart from ``nearbyResult``, because
    /// the case worth testing is the cheap pass getting through and the
    /// expensive one not.
    enum GeometryResult: Sendable {
        /// The rows come back as they are, because the stub's trails have their
        /// lines already.
        case drawn
        /// The rows come back without their lines, and the refusal beside them.
        case refused(CuratedTrailOutage)
        /// Nothing comes back, as after a cancellation.
        case thrown(any Error)
    }

    var geometryResult: GeometryResult = .drawn

    /// Held open so that a suite can watch the published half arrive first.
    var beforeListingsReturn: (@Sendable () async -> Void)?
    /// The same for a title search.
    var beforeTitleReturn: (@Sendable () async -> Void)?
    /// What a title search says about squares it could not read, or `nil` when
    /// it read them all.
    var titleGap: CuratedTrailOutage?

    /// Every route this source knows, by relation. One that is missing is one
    /// OpenStreetMap no longer has.
    private var known: [Int64: CuratedTrail] = [:]
    private let trails: [CuratedTrail]
    private let state = Mutex(Recording())

    var recording: Recording { state.withLock { $0 } }

    init(trails: [CuratedTrail] = []) {
        self.trails = trails
        nearbyResult = .success(trails)
        known = Dictionary(uniqueKeysWithValues: trails.map { ($0.relationID, $0) })
    }

    /// Keeps to `limit`, as an answer out of the squares does, so that the
    /// merge's own split is shown working on top of that.
    @concurrent
    func listings(near area: CommunitySearchArea, limit: Int) async throws -> CuratedListing {
        state.withLock { $0.areaRequests.append((area: area, limit: limit)) }
        await Task.yield()
        await beforeListingsReturn?()
        let answer = try nearbyResult.get()
        return CuratedListing(trails: Array(answer.prefix(max(0, limit))), gap: listingGap)
    }

    @concurrent
    func completed(_ listed: [CuratedTrail]) async throws -> CuratedCompletion {
        state.withLock { $0.completionSizes.append(listed.count) }
        await Task.yield()
        switch geometryResult {
        case .drawn:
            return CuratedCompletion(trails: listed)
        case .refused(let outage):
            return CuratedCompletion(
                trails: listed.map { trail in
                    var lineless = trail
                    lineless.route = []
                    return lineless
                },
                outage: outage
            )
        case .thrown(let error):
            throw error
        }
    }

    /// Filters by name as the real source does, or a merge that never passed
    /// the query along would look right.
    @concurrent
    func trails(matching query: String, near area: CommunitySearchArea?, limit: Int) async -> CuratedListing {
        state.withLock { recording in
            recording.titleQueries.append(query)
            recording.titleAreas.append(area)
        }
        await Task.yield()
        await beforeTitleReturn?()
        return CuratedListing(trails: trails.named(query, limit: limit), gap: titleGap)
    }

    /// What this device holds already, for a search that is refused. Empty, as
    /// on a device that has never searched.
    var storedTrails: [CuratedTrail] = []

    @concurrent
    func cachedTrails(near area: CommunitySearchArea, limit: Int) async -> [CuratedTrail] {
        state.withLock { $0.cacheReads.append(area) }
        await Task.yield()
        return Array(storedTrails.prefix(max(0, limit)))
    }

    /// What a lookup throws, as the real source does when it found none of the
    /// relations and Overpass refused. `nil` answers from ``known``.
    var lookupError: (any Error)?

    @concurrent
    func trails(of relationIDs: [Int64]) async throws -> [Int64: CuratedTrail] {
        state.withLock { $0.trailRequests.append(contentsOf: relationIDs) }
        await Task.yield()
        if let lookupError { throw lookupError }
        return known.filter { relationIDs.contains($0.key) }
    }
}
