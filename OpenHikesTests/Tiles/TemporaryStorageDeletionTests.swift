//
//  TemporaryStorageDeletionTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
@testable import OpenHikesShared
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
    /// In place of the App Group, where a deletion clears the widgets' files.
    private let widgetFolder: URL

    init() throws {
        fallback = try StartupModelProbe(startupIssue: StorageStartupIssue(underlyingDescription: "corrupt"))
        healthy = try StartupModelProbe(startupIssue: nil)
        widgetFolder = try Scratch.folder()
        try sandbox.save(key: Self.key)
    }

    /// What the screens hand each deletion to read the hikes with.
    private func savedHikes(on launch: StartupModelProbe) -> () throws -> [Hike] {
        { try launch.model.savedHikes(in: launch.model.container.mainContext) }
    }

    /// The same for Settings, which reads the claims.
    private func savedRows(on launch: StartupModelProbe) -> () throws -> [HikeLocalState] {
        { try launch.model.savedLocalStates(in: launch.model.container.mainContext) }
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
        let unread = savedRows(on: fallback)
        let measurement = OfflineStorageActions.measureDiskUsage(in: sandbox.cache, fetchingLocalStates: unread)
        let refused = OfflineStorageActions.clearMapCache(in: sandbox.cache, fetchingLocalStates: unread)
        await refused?.value

        #expect(refused == nil)
        #expect(sandbox.isSaved(Self.key), "a map kept for a walk with no signal is one of these")
        #expect(measurement == nil)

        let cleared = OfflineStorageActions.clearMapCache(
            in: sandbox.cache,
            fetchingLocalStates: savedRows(on: healthy)
        )
        await cleared?.value
        #expect(!sandbox.isSaved(Self.key))
    }

    @Test("Delete All Saved Tiles is refused, because the hikes would go on listing them")
    func deleteAllIsRefused() async {
        let refused = OfflineStorageActions.deleteAllTiles(
            in: sandbox.cache,
            fetchingLocalStates: savedRows(on: fallback)
        )
        await refused?.value

        #expect(refused == nil)
        #expect(sandbox.isSaved(Self.key))

        let deleted = OfflineStorageActions.deleteAllTiles(
            in: sandbox.cache,
            fetchingLocalStates: savedRows(on: healthy)
        )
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

    /// A recording whose journal outlived the save is recovered again on that
    /// launch, with the id of the hike it was saved as.
    @Test("a deleted hike leaves its widgets' files, because a saved hike can have its id")
    func deletedHikeLeavesItsWidgets() async throws {
        let kept = try await deleteHikeClaimingTheTile(on: fallback)
        #expect(kept == WidgetFiles(trail: true, map: true))

        let cleared = try await deleteHikeClaimingTheTile(on: healthy)
        #expect(cleared == WidgetFiles(trail: false, map: false))
    }

    /// Which of a pinned hike's files are there for its widget to draw.
    private struct WidgetFiles: Equatable {
        let trail: Bool
        let map: Bool
    }

    /// Deletes a pinned hike as the map's sheet does, and answers what is left
    /// of its widget's files.
    @discardableResult private func deleteHikeClaimingTheTile(
        on launch: StartupModelProbe
    ) async throws -> WidgetFiles {
        let hike = try hikeClaimingTheTile(on: launch)
        let hikeID = hike.id
        let folder = widgetFolder
        return try await SharedStore.$containerOverride.withValue(SharedStore.ContainerOverride { folder }) {
            try fileWidget(of: hikeID)
            let outcome = HikeDeletion.delete(
                hike,
                among: [hike],
                autoSave: launch.model.autoSaveController,
                storageIsDurable: launch.model.storageIsDurable,
                store: HikePhotoStore(storageRoot: Scratch.path())
            )
            if case let .committed(plan) = outcome {
                await plan?.removeExclusiveTiles(from: sandbox.cache)
            } else {
                Issue.record("the hike itself is deleted on either launch")
            }
            return widgetFiles(of: hikeID)
        }
    }

    private func fileWidget(of hikeID: UUID) throws {
        SharedStore.saveTrailSnapshot(
            SharedTrailSnapshot(
                hikeID: hikeID,
                title: "Pinned",
                tintHex: "#34C759",
                totalDistanceMeters: 1000,
                polyline: [.init(latitude: 47.5, longitude: 11), .init(latitude: 47.51, longitude: 11)]
            )
        )
        let coverage = UnitMercatorRect(originX: 0.5, originY: 0.3, width: 0.01, height: 0.01)
        SharedStore.saveBasemapSet(TrailBasemapSet(hikeID: hikeID, coverage: coverage, images: []))
        try #require(widgetFiles(of: hikeID) == WidgetFiles(trail: true, map: true))
    }

    private func widgetFiles(of hikeID: UUID) -> WidgetFiles {
        WidgetFiles(
            trail: SharedStore.loadTrailSnapshot(for: hikeID) != nil,
            map: SharedStore.loadBasemapSet(for: hikeID) != nil
        )
    }
}
