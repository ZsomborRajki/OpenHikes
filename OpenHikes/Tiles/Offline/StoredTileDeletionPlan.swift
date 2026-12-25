//
//  StoredTileDeletionPlan.swift
//  OpenHikes
//
//  Which saved tiles go with a hike. A tile's key has no hike in it, so two
//  hikes over the same ground claim the same tiles, and at low zoom every hike
//  in a country does. What a deletion may take is therefore what nobody else
//  needs.
//

import Foundation
import OpenHikesData
import SwiftData

/// One hike's tile claim and every surviving hike's, copied on the main actor
/// for the deletion that runs off it.
nonisolated struct StoredTileDeletionPlan: Sendable {
    let doomed: [String]
    let survivors: [[String]]

    /// The keys the doomed hike claims and no survivor does.
    func exclusiveTileKeys() -> Set<String> {
        assertOffMainThread("Comparing the library's tile claims must stay off the main thread")
        var keys = Set(doomed)
        for survivor in survivors where !keys.isEmpty {
            keys.subtract(survivor)
        }
        return keys
    }

    /// Works out and frees this plan's exclusive tiles.
    @concurrent
    func removeExclusiveTiles(from cache: TileCache) async {
        let keys = exclusiveTileKeys()
        guard !keys.isEmpty else { return }
        cache.removeTiles(forKeys: Array(keys))
    }
}

nonisolated extension StoredTileDeletionPlan {
    /// Copies `hike`'s claim and every surviving one, or `nil` if a read
    /// failed.
    @MainActor
    init?(removing hike: Hike, among hikes: [Hike]) {
        self.init(
            doomedClaim: { try hike.claimedTileKeys() },
            survivingClaims: { try hike.survivingTileClaims(among: hikes) }
        )
    }

    /// The refusal itself, with both reads handed in so that a test can fail
    /// either.
    init?(
        doomedClaim: () throws -> [String],
        survivingClaims: () throws -> [[String]]
    ) {
        guard let doomed = try? doomedClaim(),
              let survivors = try? survivingClaims() else { return nil }
        self.init(doomed: doomed, survivors: survivors)
    }
}

extension Hike {
    /// The tiles this hike has saved on this device. Call
    /// `AutoSaveController.flushPendingKeys()` first: tiles saved since the
    /// last drain are not in the manifest yet.
    ///
    /// Throws where ``autoSavedTileKeys`` answers none for a record that could
    /// not be read. A claim set is spent by deleting what is not in it, so a
    /// hike left out of one loses its saved map while its manifest goes on
    /// listing it.
    func claimedTileKeys() throws -> [String] {
        try resolveLocalState()?.autoSavedTileKeys ?? []
    }

    /// What must stay when this hike's tiles go: the claims of the others among
    /// `hikes`, and of every hike that is missing and has left its row.
    func survivingTileClaims(among hikes: [Hike]) throws -> [[String]] {
        let present = Set(hikes.map(\.id)).union([id])
        let missing = try modelContext?.fetch(FetchDescriptor<HikeLocalState>())
            .filter { !present.contains($0.hikeID) } ?? []
        return try hikes.filter { $0.id != id }.map { try $0.claimedTileKeys() }
            + missing.map(\.autoSavedTileKeys)
    }

    /// Whether this hike has any stored tiles: the cheap question a deletion
    /// asks first. Never a filter for a claim set; see ``claimedTileKeys()``.
    var hasStoredTiles: Bool { !autoSavedTileKeys.isEmpty }
}
