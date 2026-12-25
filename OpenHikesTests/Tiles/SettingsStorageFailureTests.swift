//
//  SettingsStorageFailureTests.swift
//  OpenHikesTests
//
//  The Settings storage actions when the claim fetch fails. `Clear Map Cache`
//  frees every tile the claim set does not name, the saved ones included, so a
//  failed fetch read as an empty set would delete every hike's offline map.
//  `LaunchSweepFailureTests` says why ``OfflineStorageActions`` is handed its
//  fetch.
//
//  A *failing* action runs first over two saved tiles, one of them claimed,
//  then a *healthy* one. The unclaimed tile going is what shows that the first
//  could have deleted something, and the claimed tile still being there is the
//  assertion. Each action's task is awaited before them; `nil` is the refusal
//  itself, and a refusal queues nothing.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The failure a `ModelContext` cannot be made to produce.
private struct ClaimFetchFailure: Error {}

@Suite("Settings storage actions under a failed claim fetch")
struct SettingsStorageFailureTests {
    /// The tile a hike claims, and the one nothing does. Both are written into
    /// the durable directory — `OSMTilesSaved` — because that is where the
    /// stakes are: browsing residue is re-fetched for free, while a tile in
    /// there was saved on purpose for a walk with no signal.
    private static let claimedKey = "osm/14/8723/5685@2.0"
    private static let strayKey = "osm/14/8724/5685@2.0"

    /// What a red run on this suite means, in the terms the user would meet it.
    private static let emptyClaimSetComment: Comment = """
        The failed claim fetch cleared the cache with an empty claim set. In the app this deletes \
        every tile every hike downloaded for offline use, from a button whose own footer says \
        clearing costs the hiker nothing offline.
        """

    /// One hike claiming exactly one of the two tiles on disk.
    private func sandboxWithClaimedTile() throws -> (sandbox: TileSandbox, hike: Hike) {
        let sandbox = TileSandbox()
        try sandbox.save(key: Self.claimedKey)
        try sandbox.save(key: Self.strayKey)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Downloaded for a walk with no signal")
        hike.autoSavedTileKeys = [Self.claimedKey]
        try #require(hike.hasStoredTiles, "a hike claiming nothing cannot witness anything")
        return (sandbox, hike)
    }

    private func rows(of hike: Hike) -> [HikeLocalState] { [hike.localState].compactMap(\.self) }

    /// The assertion the whole file exists for.
    @Test("a claim fetch that throws clears no tile, not even an unclaimed one")
    func failedClaimFetchClearsNothing() async throws {
        let (sandbox, hike) = try sandboxWithClaimedTile()

        let refused = OfflineStorageActions.clearMapCache(in: sandbox.cache) {
            throw ClaimFetchFailure()
        }
        await refused?.value

        #expect(refused == nil, "a claim fetch that failed must not reach the cache at all")
        #expect(sandbox.isSaved(Self.claimedKey), Self.emptyClaimSetComment)
        #expect(sandbox.isSaved(Self.strayKey), Self.emptyClaimSetComment)

        // The control, in the same test: the stray tile was deletable all
        // along, so the assertions above are about the refusal rather than
        // about a sandbox the sweep could never reach.
        let healthy = try #require(OfflineStorageActions.clearMapCache(in: sandbox.cache) { rows(of: hike) })
        await healthy.value

        #expect(!sandbox.isSaved(Self.strayKey))
        #expect(sandbox.isSaved(Self.claimedKey), Self.emptyClaimSetComment)
    }

    @Test("every hike's tiles are measured as saved, and stay when the cache is cleared")
    func everyHikesTilesAreKept() async throws {
        let sandbox = TileSandbox()
        let context = try Fixture.modelContext()
        let claimedKeys = [Self.claimedKey, "osm/14/8725/5685@2.0"]
        let hikes = claimedKeys.map { key in
            Fixture.hike(in: context) { $0.autoSavedTileKeys = [key] }
        }
        for key in claimedKeys + [Self.strayKey] { try sandbox.save(key: key) }

        let measurement = try #require(
            OfflineStorageActions.measureDiskUsage(in: sandbox.cache) { hikes.compactMap(\.localState) }
        )
        let usage = try #require(await measurement.value)
        #expect(usage.claimed == 2 * TileStore.tileByteCount)
        #expect(usage.unclaimed == TileStore.tileByteCount)

        let sweep = try #require(
            OfflineStorageActions.clearMapCache(in: sandbox.cache) { hikes.compactMap(\.localState) }
        )
        await sweep.value
        #expect(claimedKeys.allSatisfy(sandbox.isSaved))
        #expect(!sandbox.isSaved(Self.strayKey))
    }

    /// Its row is what iCloud leaves behind of a hike it takes off the device.
    @Test("a hike that is missing keeps its tiles from a cache clear, and gives them up to Delete All")
    func missingHikesTilesAreClaimed() async throws {
        let (sandbox, hike) = try sandboxWithClaimedTile()
        let context = try #require(hike.modelContext)
        context.delete(hike)
        try context.save()
        let rows = try context.fetch(FetchDescriptor<HikeLocalState>())
        try #require(rows.map(\.autoSavedTileKeys) == [[Self.claimedKey]])

        await OfflineStorageActions.clearMapCache(in: sandbox.cache) { rows }?.value
        #expect(sandbox.isSaved(Self.claimedKey))
        #expect(!sandbox.isSaved(Self.strayKey))

        await OfflineStorageActions.deleteAllTiles(in: sandbox.cache) { rows }?.value
        #expect(!sandbox.isSaved(Self.claimedKey))
        #expect(rows.map(\.autoSavedTileKeys) == [[]], "or it would come back claiming tiles that are gone")
    }

    /// And the boundary the guard is *not* allowed to blur: a library with no
    /// hikes in it is an honestly empty claim set, and that one does clear.
    /// This is precisely the case a `?? []` makes indistinguishable from a
    /// failure, which is why the distinction lives in the type.
    @Test("a library with no hikes is an honest empty claim, and clears")
    func emptyLibraryStillClears() async throws {
        let sandbox = TileSandbox()
        try sandbox.save(key: Self.strayKey)

        let sweep = try #require(OfflineStorageActions.clearMapCache(in: sandbox.cache) { [] })
        await sweep.value

        #expect(!sandbox.isSaved(Self.strayKey))
    }

    /// The measurement is the same guard seen from the other side, and it is
    /// the brake rather than a cosmetic detail: both buttons in the section are
    /// disabled while `usage` is `nil`, so a claim set that cannot be built
    /// leaves the screen unable to delete anything at all.
    @Test("a claim fetch that throws measures nothing, which disables both buttons")
    func failedClaimFetchMeasuresNothing() {
        let sandbox = TileSandbox()
        let measurement = OfflineStorageActions.measureDiskUsage(in: sandbox.cache) {
            throw ClaimFetchFailure()
        }

        #expect(measurement == nil, "an unmeasurable claim set must not be reported as zero coverage")
    }

    /// "Delete All Saved Tiles" deletes everything by design, so what the fetch
    /// buys it is the other half of its promise: no hike left listing tiles
    /// that are gone. A fetch that failed would clear no manifest, and every
    /// hike sheet would go on reporting offline coverage that no longer exists.
    @Test("a claim fetch that throws deletes no tile and empties no manifest")
    func failedClaimFetchDeletesNothing() async throws {
        let (sandbox, hike) = try sandboxWithClaimedTile()

        let refused = OfflineStorageActions.deleteAllTiles(in: sandbox.cache) {
            throw ClaimFetchFailure()
        }
        await refused?.value

        #expect(refused == nil, "a claim fetch that failed must not reach the cache at all")
        #expect(sandbox.isSaved(Self.claimedKey))
        #expect(sandbox.isSaved(Self.strayKey))
        #expect(
            hike.autoSavedTileKeys == [Self.claimedKey],
            "a manifest emptied beside tiles that survived claims coverage the device no longer has"
        )

        let healthy = try #require(OfflineStorageActions.deleteAllTiles(in: sandbox.cache) { rows(of: hike) })
        await healthy.value

        #expect(!sandbox.isSaved(Self.claimedKey))
        #expect(!sandbox.isSaved(Self.strayKey))
        #expect(hike.autoSavedTileKeys.isEmpty)
    }
}
