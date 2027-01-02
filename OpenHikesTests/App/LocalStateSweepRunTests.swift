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
    private let workouts = StubWorkoutWriter()

    private var context: ModelContext { container.mainContext }

    init() throws {
        container = try Fixture.modelContainer()
        wait = try UnclaimedWait.scratch()
        try tiles.save(key: Self.tileKey)
    }

    /// A launch whose map has appeared, with its tile trim finished.
    private func launch(isUnlocked: @escaping () -> Bool = { true }) async -> OpenHikesModel {
        let recorder = HikeRecorder(
            container: container,
            photoStore: photos,
            workoutWriter: workouts,
            journalDirectory: Scratch.path()
        )
        let model = Fixture.appModel(in: container, tiles: tiles, recorder: recorder)
        let files = LaunchSweepFiles(tiles: tiles.cache, photos: photos, localStates: wait, tileLimit: 1)
        await model.runLaunchSweeps(in: context, files: files, isUnlocked: isUnlocked)?.value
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

        for _ in 0..<3 { _ = await launch() }
        #expect(row(of: hikeID) != nil)
        #expect(tiles.isSaved(Self.tileKey), "the row still claims it")

        // Signed in. The first import has brought only another hike when the app
        // ends, and the next launch begins with that one.
        let returning = await launch()
        _ = Fixture.hike(in: context, title: "Back first")
        try context.save()
        finishImport(on: returning)
        finishImport(on: await launch())
        try #require(row(of: hikeID) != nil)
        #expect(tiles.isSaved(Self.tileKey))
        let back = Fixture.hike(in: context, title: "Back")
        back.id = hikeID
        try context.save()
        finishImport(on: await launch())

        #expect(back.autoSavedTileKeys == [Self.tileKey])
        #expect(back.listOrder == 3)
    }

    @Test("a hike deleted on another device gives up its row once it has been missing for long enough")
    func deletedElsewhereIsSwept() async throws {
        _ = Fixture.hike(in: context, title: "Still here")
        let hikeID = try missingHike()

        let importing = await launch()
        finishImport(on: importing)
        #expect(row(of: hikeID) != nil, "it could be on its way back")

        wait.passAlmost(for: hikeID)
        #expect(row(of: hikeID) != nil, "until iCloud has answered again")
        finishImport(on: importing)
        #expect(row(of: hikeID) == nil)
        #expect(tiles.isSaved(Self.tileKey))

        _ = await launch()
        #expect(!tiles.isSaved(Self.tileKey))
    }

    @Test("a hike deleted on another device gives up the workout this one wrote, and only once its row goes")
    func deletedElsewhereLeavesHealth() async throws {
        _ = Fixture.hike(in: context, title: "Still here")
        let unwritten = try missingHike()
        let written = try missingHike()
        try HikeLocalState.forHike(written, in: context).wroteToHealth = true
        try context.save()

        let importing = await launch()
        finishImport(on: importing)
        try #require(row(of: written) != nil)

        wait.passAlmost(for: unwritten, written)
        finishImport(on: importing)
        try #require(row(of: unwritten) == nil && row(of: written) == nil)

        await settleDelegateHop(until: "Health to be asked for the swept hike's workout") {
            !workouts.deleted.isEmpty
        }
        #expect(workouts.deleted == [written], "once, and never for a hike this device did not write")
    }

    @Test("an import on a locked phone keeps the row, which is what a later one finds the workout by")
    func lockedPhoneKeepsTheRow() async throws {
        _ = Fixture.hike(in: context, title: "Still here")
        let written = try missingHike()
        try HikeLocalState.forHike(written, in: context).wroteToHealth = true
        try context.save()
        wait.passAlmost(for: written)
        var isUnlocked = false
        let importing = await launch { isUnlocked }

        finishImport(on: importing)
        #expect(row(of: written) != nil)

        isUnlocked = true
        finishImport(on: importing)
        #expect(row(of: written) == nil)
        await settleDelegateHop(until: "Health to be asked for the swept hike's workout") {
            !workouts.deleted.isEmpty
        }
        #expect(workouts.deleted == [written])
    }
}
