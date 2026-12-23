//
//  TileOwnership.swift
//  OpenHikes
//
//  Which cached tiles a hike lays claim to. A tile's key has no hike in it, so
//  two hikes over the same ground claim the same tiles, and at low zoom every
//  hike in a country does. What a deletion may take is therefore what nobody
//  else needs.
//
//  A plain value taken on the main actor, for the deletion that runs off it.
//

import Foundation
import OpenHikesData

nonisolated struct TileOwnership: Sendable {
    private let autoSavedTileKeys: [String]

    /// Snapshots `hike`'s claims. Call `AutoSaveController.flushPendingKeys()`
    /// first: tiles saved since the last drain are not in the manifest yet.
    init(_ hike: Hike) {
        autoSavedTileKeys = hike.autoSavedTileKeys
    }

    /// Every cache key this hike claims.
    var tileKeys: Set<String> { Set(autoSavedTileKeys) }

    /// The keys `self` claims that none of `others` do: what can be deleted
    /// with this hike.
    func exclusiveTileKeys(against others: [Self]) -> Set<String> {
        var keys = tileKeys
        for other in others where !keys.isEmpty {
            keys.subtract(other.autoSavedTileKeys)
        }
        return keys
    }
}

/// Snapshots one hike's tile claims and every surviving hike's on the main
/// actor, then works out what to delete off it.
///
/// A claim that could not be read refuses the plan rather than shortening it. A
/// survivor left out is not a hike that claims nothing: its saved map would be
/// deleted while its manifest went on listing it.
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

    func exclusiveTileKeys() -> Set<String> {
        doomed.exclusiveTileKeys(against: survivors)
    }

    /// Works out and frees this plan's exclusive tiles. `@concurrent`, because
    /// the deletion asserts it is off the main thread and a `Task` started on
    /// the main actor stays on it.
    @concurrent
    func removeExclusiveTiles(from cache: TileCache) async {
        let keys = exclusiveTileKeys()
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

nonisolated extension [TileOwnership] {
    /// Every key any of these hikes claims.
    var claimedKeys: Set<String> { reduce(into: Set()) { $0.formUnion($1.tileKeys) } }
}

extension Hike {
    /// This hike's tile claim, or `nil` if it holds no tiles on this device.
    /// Throws where ``hasStoredTiles`` would answer `false` for a record that
    /// could not be read.
    func tileClaim() throws -> TileOwnership? {
        guard try resolveLocalState() != nil, hasStoredTiles else { return nil }
        return TileOwnership(self)
    }

    /// Whether this hike has any stored tiles: the cheap question a deletion
    /// asks first. Never a filter for a claim set; see ``tileClaim()``.
    var hasStoredTiles: Bool { !autoSavedTileKeys.isEmpty }
}
