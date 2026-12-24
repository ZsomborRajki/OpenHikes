//
//  TemporaryStorageDeletionTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// What a tap deletes on a launch that could not open the saved hikes, whose
/// maps are on the disk all the same. The same tap on a launch that opened them
/// is each test's control.
@Suite("Deleting maps when the saved hikes could not be opened")
struct TemporaryStorageDeletionTests {
    /// Saved for a hike the fallback does not hold. A hike made on that launch
    /// over the same ground claims it too.
    private static let key = "osm/14/8723/5685@2.0"

    private let sandbox = TileSandbox()
    private let fallback: StartupModelProbe
    private let healthy: StartupModelProbe

    init() throws {
        fallback = try StartupModelProbe(startupIssue: StorageStartupIssue(underlyingDescription: "corrupt"))
        healthy = try StartupModelProbe(startupIssue: nil)
        try sandbox.save(key: Self.key)
    }

    /// What the screens hand each deletion to read the hikes with.
    private func savedHikes(on launch: StartupModelProbe) -> () throws -> [Hike] {
        { try launch.model.savedHikes(in: launch.model.container.mainContext) }
    }

    private func hikeClaimingTheTile(on launch: StartupModelProbe) throws -> Hike {
        let context = launch.model.container.mainContext
        let hike = Fixture.hike(in: context, title: "Imported again, the library looking empty")
        hike.autoSavedTileKeys = [Self.key]
        try context.save()
        return hike
    }

    @Test("Clear Map Cache is refused, and no saved map is counted as cache")
    func clearMapCacheIsRefused() async {
        let unread = savedHikes(on: fallback)
        let measurement = OfflineStorageActions.measureDiskUsage(in: sandbox.cache, fetchingHikes: unread)
        let refused = OfflineStorageActions.clearMapCache(in: sandbox.cache, fetchingHikes: unread)
        await refused?.value

        #expect(refused == nil)
        #expect(sandbox.isSaved(Self.key), "a map kept for a walk with no signal is one of these")
        #expect(measurement == nil)

        let cleared = OfflineStorageActions.clearMapCache(in: sandbox.cache, fetchingHikes: savedHikes(on: healthy))
        await cleared?.value
        #expect(!sandbox.isSaved(Self.key))
    }

    @Test("Delete All Saved Tiles is refused, because the hikes would go on listing them")
    func deleteAllIsRefused() async {
        let refused = OfflineStorageActions.deleteAllTiles(in: sandbox.cache, fetchingHikes: savedHikes(on: fallback))
        await refused?.value

        #expect(refused == nil)
        #expect(sandbox.isSaved(Self.key))

        let deleted = OfflineStorageActions.deleteAllTiles(in: sandbox.cache, fetchingHikes: savedHikes(on: healthy))
        await deleted?.value
        #expect(!sandbox.isSaved(Self.key))
    }

    @Test("a hike's own saved map is not deleted, because a saved hike can share it")
    func hikesOwnMapIsRefused() throws {
        let hike = try hikeClaimingTheTile(on: fallback)
        let refused = StoredTileDeletion.delete(
            storedTilesOf: hike,
            autoSave: fallback.model.autoSaveController,
            fetchingHikes: savedHikes(on: fallback)
        )

        guard case .refused(.claimsUnreadable) = refused else {
            Issue.record("the row has to say that the other hikes could not be read")
            return
        }
        #expect(hike.autoSavedTileKeys == [Self.key])

        let deleted = StoredTileDeletion.delete(
            storedTilesOf: try hikeClaimingTheTile(on: healthy),
            autoSave: healthy.model.autoSaveController,
            fetchingHikes: savedHikes(on: healthy)
        )
        guard case .committed = deleted else {
            Issue.record("a launch that opened its hikes deletes the map")
            return
        }
    }

    @Test("a deleted hike leaves its tiles, because a saved hike can share them")
    func deletedHikeFreesNoTile() async throws {
        try await deleteHikeClaimingTheTile(on: fallback)
        #expect(sandbox.isSaved(Self.key))

        try await deleteHikeClaimingTheTile(on: healthy)
        #expect(!sandbox.isSaved(Self.key))
    }

    private func deleteHikeClaimingTheTile(on launch: StartupModelProbe) async throws {
        let hike = try hikeClaimingTheTile(on: launch)
        let outcome = HikeDeletion.delete(
            hike,
            among: [hike],
            autoSave: launch.model.autoSaveController,
            storageIsDurable: launch.model.storageIsDurable,
            store: HikePhotoStore(storageRoot: Scratch.path())
        )
        guard case let .committed(plan) = outcome else {
            Issue.record("the hike itself is deleted on either launch")
            return
        }
        await plan?.removeExclusiveTiles(from: sandbox.cache)
    }
}
