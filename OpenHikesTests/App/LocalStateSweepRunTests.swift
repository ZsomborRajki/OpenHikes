//
//  LocalStateSweepRunTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// When a launch sweeps the rows of hikes that are gone, over one store opened
/// launch after launch. What a sweep takes is `LaunchLocalStateSweepTests`'
/// subject.
@MainActor
@Suite("When the rows of missing hikes are swept")
struct LocalStateSweepRunTests {
    private static let tileKey = "osm/14/8723/5685@2.0"

    private let container: ModelContainer
    private let tiles = TileSandbox()
    private let photos = HikePhotoStore(storageRoot: Scratch.path())

    private var context: ModelContext { container.mainContext }

    init() throws {
        container = try Fixture.modelContainer()
        try tiles.save(key: Self.tileKey)
    }

    /// A launch with no map yet, as one in the background is.
    private func launchInTheBackground() throws -> OpenHikesModel {
        try StartupModelProbe(startupIssue: nil, over: container).model
    }

    /// Has the map appear, and its tile trim finish.
    private func showMap(of model: OpenHikesModel) async {
        let files = LaunchSweepFiles(tiles: tiles.cache, photos: photos, tileLimit: 1)
        await model.runLaunchSweeps(in: context, files: files)?.value
        await TileCache.performMaintenance { /* Behind the trim. */ }
    }

    private func launch() async throws -> OpenHikesModel {
        let model = try launchInTheBackground()
        await showMap(of: model)
        return model
    }

    private func finishImport(on model: OpenHikesModel) {
        let pass = CloudSyncPass(id: UUID(), startDate: .now)
        model.cloudSync.apply(CloudSyncEvent(pass: pass, outcome: .imported))
    }

    /// A hike with a saved tile and a place in the list, which then goes from
    /// the store the way iCloud takes one: its row is not looked at.
    private func missingHike() throws -> UUID {
        let hike = Fixture.hike(in: context, title: "Taken away") { hike in
            hike.autoSavedTileKeys = [Self.tileKey]
            hike.listOrder = 3
        }
        let id = hike.id
        try context.save()
        context.delete(hike)
        try context.save()
        return id
    }

    private func row(of hikeID: UUID) -> HikeLocalState? {
        HikeLocalState.existing(for: hikeID, in: context)
    }

    @Test("signed out for several launches and in again, a hike finds its row and its tiles as they were")
    func signingInAgainFindsTheRow() async throws {
        let hikeID = try missingHike()

        for _ in 0..<3 { _ = try await launch() }
        #expect(row(of: hikeID) != nil)
        #expect(tiles.isSaved(Self.tileKey), "the row still claims it")

        // Signed in: the launch begins with no hike, and its first import has
        // brought only another one.
        let returning = try await launch()
        _ = Fixture.hike(in: context, title: "Back first")
        try context.save()
        finishImport(on: returning)
        try #require(row(of: hikeID) != nil)
        let back = Fixture.hike(in: context, title: "Back")
        back.id = hikeID
        try context.save()
        finishImport(on: returning)

        #expect(back.autoSavedTileKeys == [Self.tileKey])
        #expect(back.listOrder == 3)
    }

    /// iCloud wakes the app for an import, and the hiker opens it later, by when
    /// some of the hikes are back.
    @Test("hikes that began to come back before the map was there keep their rows too")
    func returningInTheBackgroundKeepsTheRow() async throws {
        let hikeID = try missingHike()

        let returning = try launchInTheBackground()
        _ = Fixture.hike(in: context, title: "Back first")
        try context.save()
        finishImport(on: returning)
        await showMap(of: returning)
        finishImport(on: returning)

        #expect(row(of: hikeID) != nil)
        #expect(tiles.isSaved(Self.tileKey))
    }

    @Test("a hike deleted on another device gives up its row at the import, and its tiles at the next launch")
    func deletedElsewhereIsSwept() async throws {
        _ = Fixture.hike(in: context, title: "Still here")
        let hikeID = try missingHike()

        let importing = try await launch()
        #expect(row(of: hikeID) != nil, "until iCloud has answered, it could be on its way back")
        finishImport(on: importing)
        #expect(row(of: hikeID) == nil)

        let another = try missingHike()
        finishImport(on: importing)
        #expect(row(of: another) == nil, "deleted there while the app was open here")
        #expect(tiles.isSaved(Self.tileKey))

        _ = try await launch()
        #expect(!tiles.isSaved(Self.tileKey))
    }
}
