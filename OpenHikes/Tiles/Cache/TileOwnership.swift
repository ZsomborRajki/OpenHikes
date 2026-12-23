//
//  TileOwnership.swift
//  OpenHikes
//
//  Which cached tiles a hike lays claim to. A tile's key has no hike in it, so
//  two hikes over the same ground claim the same tiles, and at low zoom every
//  hike in a country does. What a deletion may take is therefore what nobody
//  else needs.
//
//  A plain value taken on the main actor, because working the keys out is a
//  tile budget's trigonometry per download and must run off it.
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated struct TileOwnership: Sendable {
    private let route: [RouteCoordinate]
    private let offlineDownloads: [OfflineDownloadRecord]
    private let autoSavedTileKeys: [String]

    /// Snapshots `hike`'s claims. Call `AutoSaveController.flushPendingKeys()`
    /// first: tiles saved since the last drain are not in the manifest yet.
    init(_ hike: Hike) {
        route = hike.route
        offlineDownloads = hike.offlineDownloads
        autoSavedTileKeys = hike.autoSavedTileKeys
    }

    /// Whether this hike has any stored tiles: the cheap check before
    /// `tileKeys()`.
    var hasStoredTiles: Bool { !offlineDownloads.isEmpty || !autoSavedTileKeys.isEmpty }

    /// Every cache key this hike claims: the tiles each download covered, and
    /// the ones auto-saved.
    ///
    /// A complete download's are worked out from the box it was planned over,
    /// not from the route, which may have been redrawn since. The route is only
    /// for a record written before the box was kept.
    func tileKeys() throws(CancellationError) -> Set<String> {
        guard hasStoredTiles else { return [] }
        let coordinates = route.map(\.clCoordinate)
        return try Set(
            OfflineTileDownloader.storedTileKeys(
                route: coordinates,
                offlineDownloads: offlineDownloads
            )
        ).union(autoSavedTileKeys)
    }

    /// The keys `self` claims that none of `others` do: what can be deleted
    /// with this hike.
    ///
    /// Cancellation is thrown on, so nothing is deleted: a half-read survivor
    /// would under-report its claims, and lose tiles it still needs.
    func exclusiveTileKeys(
        against others: [Self]
    ) throws(CancellationError) -> Set<String> {
        var keys = try tileKeys()
        for other in others where other.hasStoredTiles {
            keys.subtract(try other.tileKeys())
            if keys.isEmpty { break }
        }
        return keys
    }
}

/// Snapshots one hike's tile claims and every surviving hike's on the main
/// actor, then works out what to delete off it.
///
/// A claim that could not be read refuses the plan rather than shortening it. A
/// survivor left out is not a hike that claims nothing: its downloaded map
/// would be deleted while its manifest went on listing it.
nonisolated struct StoredTileDeletionPlan: Sendable {
    private let doomed: TileOwnership
    private let survivors: [TileOwnership]

    /// Snapshots `hike`'s claim and every surviving one, or `nil` if a read
    /// failed. Through ``Hike/tileClaim()``, because ``Hike/hasStoredTiles``
    /// answers `false` for a hike whose record could not be read.
    @MainActor
    init?(removing hike: Hike, among hikes: [Hike]) {
        self.init(
            // No sidecar row claims nothing, which is a plan that deletes
            // nothing.
            doomedClaim: { try hike.tileClaim() ?? TileOwnership(hike) },
            survivingClaims: { try TileOwnership.claims(of: hikes.filter { $0.id != hike.id }) }
        )
    }

    /// The rule itself, with both claim reads handed in, because nothing makes
    /// a `ModelContext` throw on demand and the refusal is the branch that
    /// matters.
    init?(
        doomedClaim: () throws -> TileOwnership,
        survivingClaims: () throws -> [TileOwnership]
    ) {
        guard let claim = try? doomedClaim(),
              let claims = try? survivingClaims() else { return nil }
        doomed = claim
        survivors = claims
    }

    /// The plan for a caller that has read both claims itself, as
    /// ``StoredTileDeletion`` does before it writes anything.
    init(doomed: TileOwnership, survivors: [TileOwnership]) {
        self.doomed = doomed
        self.survivors = survivors
    }

    func exclusiveTileKeys() throws(CancellationError) -> Set<String> {
        try doomed.exclusiveTileKeys(against: survivors)
    }

    /// Works out and frees this plan's exclusive tiles. `@concurrent`, because
    /// both halves assert they are off the main thread and a `Task` started on
    /// the main actor stays on it.
    @concurrent
    func removeExclusiveTiles(from cache: TileCache) async {
        let keys: Set<String>
        do throws(CancellationError) {
            keys = try exclusiveTileKeys()
        } catch {
            // Cancelled: delete nothing, as ``exclusiveTileKeys()`` says.
            return
        }
        guard !keys.isEmpty else { return }
        cache.removeTiles(forKeys: Array(keys))
    }
}

extension TileOwnership {
    /// The claims of every hike in `hikes` that holds tiles on this device.
    /// Throws when one cannot be read: a claim set is spent by deleting what is
    /// not in it, so a short one deletes a map somebody saved.
    static func claims(of hikes: [Hike]) throws -> [Self] {
        try hikes.compactMap { try $0.tileClaim() }
    }
}

extension Hike {
    /// This hike's tile claim, or `nil` if it holds no tiles on this device.
    /// Throws where ``hasStoredTiles`` would answer `false` for a record that
    /// could not be read.
    func tileClaim() throws -> TileOwnership? {
        guard try resolveLocalState() != nil, hasStoredTiles else { return nil }
        return TileOwnership(self)
    }

    /// Whether this hike has any stored tiles, without touching `route`: the
    /// cheap question a deletion asks first. Never a filter for a claim set;
    /// see ``tileClaim()``.
    var hasStoredTiles: Bool { !offlineDownloads.isEmpty || !autoSavedTileKeys.isEmpty }

    /// Pins every download recorded without an
    /// ``OfflineDownloadRecord/footprint`` to the box of the route it has now.
    /// Called before the route is replaced, so the claim stays on the tiles
    /// that were fetched. Harmless if the edit is then refused.
    func pinUnboxedDownloads() {
        let downloads = offlineDownloads
        guard downloads.contains(where: { $0.footprint == nil }),
              let box = TileBoundingBox(route: route.map(\.clCoordinate)) else { return }
        offlineDownloads = downloads.map { record in
            var pinned = record
            pinned.footprint = pinned.footprint ?? box.footprint
            return pinned
        }
    }
}
