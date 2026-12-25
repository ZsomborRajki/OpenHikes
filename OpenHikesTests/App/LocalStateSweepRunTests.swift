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
    private let wait: UnclaimedWait

    private var context: ModelContext { container.mainContext }

    init() throws {
        container = try Fixture.modelContainer()
        wait = try UnclaimedWait.scratch()
        try tiles.save(key: Self.tileKey)
    }

    /// A launch whose map has appeared, with its tile trim finished.
    private func launch() async throws -> OpenHikesModel {
        let model = try StartupModelProbe(startupIssue: nil, over: container).model
        let files = LaunchSweepFiles(tiles: tiles.cache, photos: photos, localStates: wait, tileLimit: 1)
        await model.runLaunchSweeps(in: context, files: files)?.value
        await TileCache.performMaintenance { /* Behind the trim. */ }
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

        // Signed in. The first import has brought only another hike when the app
        // ends, and the next launch begins with that one.
        let returning = try await launch()
        _ = Fixture.hike(in: context, title: "Back first")
        try context.save()
        finishImport(on: returning)
        finishImport(on: try await launch())
        try #require(row(of: hikeID) != nil)
        #expect(tiles.isSaved(Self.tileKey))
        let back = Fixture.hike(in: context, title: "Back")
        back.id = hikeID
        try context.save()
        finishImport(on: try await launch())

        #expect(back.autoSavedTileKeys == [Self.tileKey])
        #expect(back.listOrder == 3)
    }

    @Test("a hike deleted on another device gives up its row once it has been missing for long enough")
    func deletedElsewhereIsSwept() async throws {
        _ = Fixture.hike(in: context, title: "Still here")
        let hikeID = try missingHike()

        let importing = try await launch()
        finishImport(on: importing)
        #expect(row(of: hikeID) != nil, "it could be on its way back")

        wait.passAlmost(for: hikeID)
        #expect(row(of: hikeID) != nil, "until iCloud has answered again")
        finishImport(on: importing)
        #expect(row(of: hikeID) == nil)
        #expect(tiles.isSaved(Self.tileKey))

        _ = try await launch()
        #expect(!tiles.isSaved(Self.tileKey))
    }
}
