//
//  ShownTotalsTests.swift
//  OpenHikesTests
//
//  *Totals* stays true to the library while it is up, and sums it again only
//  for a save its figures read (#1704). See `ShownTotals.swift`.
//
//  Sums are counted by ``ShownTotals/sums``, so "summed nothing" is a number
//  rather than a timing, and a pass that sums nothing is waited for by the
//  wakes it answered (``ShownTotalsStage/settle()``). A save through the main
//  context is told by its own `didSave`; one by any other context, as the
//  mirroring import makes it, by the store's remote change and its history,
//  which an in-memory store does not keep, so those tests open both stores
//  on disk, as the app does.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@Suite("Shown totals")
struct ShownTotalsTests {
    /// Longer than a ridge walk, so the hike is the library's longest.
    nonisolated private static let longMeters = 5000.0

    @Test("an empty library's figures fill in when its first hike is saved")
    func anEmptyLibraryFillsIn() async throws {
        let stage = try ShownTotalsStage()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the empty library is summed") { stage.shown.totals != nil }
        #expect(stage.shown.totals?.allTime.outings == 0, "the screen says what would count")

        let hike = Fixture.hike(in: stage.main, title: "First")
        try stage.main.save()
        await settleDelegateHop(until: "the first hike is counted") { stage.shown.totals?.allTime.outings == 1 }
        #expect(stage.shown.totals?.longest?.hikeID == hike.id)
    }

    @Test("a hike deleted while the screen is up leaves its figures and its record")
    func aDeletedHikeLeaves() async throws {
        let stage = try ShownTotalsStage()
        let kept = Fixture.hike(in: stage.main, title: "Kept")
        let deleted = Fixture.hike(in: stage.main, title: "Deleted") { $0.distanceMeters = Self.longMeters }
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "both hikes are counted") { stage.shown.totals?.allTime.outings == 2 }
        #expect(stage.shown.totals?.longest?.hikeID == deleted.id)

        stage.main.delete(deleted)
        try stage.main.save()
        await settleDelegateHop(until: "the deleted hike is no longer counted") {
            stage.shown.totals?.allTime.outings == 1
        }
        #expect(stage.shown.totals?.longest?.hikeID == kept.id, "a record does not open a hike that is gone")
    }

    /// A recording's draft, a place and the device-local store are each saved
    /// while the figures stay as they were. The draft finishing is what says
    /// the screen was listening all along.
    @Test("a save the figures do not read sums nothing")
    func anUnrelatedSaveSumsNothing() async throws {
        let stage = try ShownTotalsStage()
        let hike = Fixture.hike(in: stage.main, title: "Counted")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is summed") { stage.shown.totals?.allTime.outings == 1 }
        await stage.settle()
        let summed = stage.shown.sums

        let draft = Fixture.hike(in: stage.main, title: "Draft", route: []) { $0.isRecording = true }
        try stage.main.save()
        await stage.settle()
        stage.main.insert(TrailPoint(hikeID: hike.id, place: TrailPlace(latitude: 37.331, longitude: -122.03)))
        try stage.main.save()
        await stage.settle()
        hike.autoSavedTileKeys = ["osm_carto/15/5279/12706"]
        try stage.main.save()
        await stage.settle()
        #expect(stage.shown.sums == summed)

        draft.replaceRoute(with: Fixture.ridgeRoute)
        draft.isRecording = false
        try stage.main.save()
        await settleDelegateHop(until: "the finished recording is counted") {
            stage.shown.totals?.allTime.outings == 2
        }
        #expect(stage.shown.sums == summed + 1)
    }

    /// The sum reads the store after the listing that decided to sum, so a
    /// hike can be saved between the two and deleted before the next pass
    /// lists: in neither listing, but in the figures, which only the rows the
    /// sum read can say.
    @Test("a hike the sum read and that was deleted before the next listing leaves the figures")
    func aHikeOnlyTheSumReadLeaves() async throws {
        let passing = PassingHike()
        let stage = try ShownTotalsStage(summing: passing.sum, listing: passing.list)
        let kept = Fixture.hike(in: stage.main, title: "Kept")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the passing hike has been saved and deleted") { passing.isGone }
        await stage.settle()
        #expect(stage.shown.totals?.allTime.outings == 1)
        #expect(stage.shown.totals?.longest?.hikeID == kept.id, "a record does not open a hike that is gone")
    }

    /// The owed sum is made by whatever wakes the screen next, here a draft's
    /// save, which would otherwise sum nothing.
    @Test("a sum that failed shows the failure, and the next save sums again")
    func aFailedSumIsOwed() async throws {
        let failures = FailingSums(count: 1)
        let stage = try ShownTotalsStage(summing: failures.sum)
        _ = Fixture.hike(in: stage.main, title: "Counted")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the failure is shown") { stage.shown.couldNotRead }
        #expect(stage.shown.totals == nil, "nothing is summed from half a read")

        _ = Fixture.hike(in: stage.main, title: "Draft", route: []) { $0.isRecording = true }
        try stage.main.save()
        await settleDelegateHop(until: "the library is summed again") { stage.shown.totals?.allTime.outings == 1 }
        #expect(!stage.shown.couldNotRead)
    }

    /// A hike reaching this device from the hiker's other one: another
    /// context's insert, which only the store's remote change tells of.
    @Test("a hike saved elsewhere is counted")
    func aHikeSavedElsewhereIsCounted() async throws {
        let stage = try ShownTotalsStage(onDisk: true)
        let first = Fixture.hike(in: stage.main, title: "First")
        try await RemoteChangeLog.save(stage.main, settling: first)
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is summed") { stage.shown.totals?.allTime.outings == 1 }

        let imported = try await Self.insertElsewhere(in: stage.container)
        await settleDelegateHop(until: "the imported hike is counted") { stage.shown.totals?.allTime.outings == 2 }
        #expect(stage.shown.totals?.longest?.hikeID == imported)
    }

    /// An edit mirrored in from the hiker's other device: another context's
    /// save of a counted row, which only the store's history names.
    @Test("a hike renamed elsewhere is summed again")
    func aHikeRenamedElsewhereIsSummedAgain() async throws {
        let stage = try ShownTotalsStage(onDisk: true)
        let hike = Fixture.hike(in: stage.main, title: "Before")
        try await RemoteChangeLog.save(stage.main, settling: hike)
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is summed") { stage.shown.totals?.longest?.title == "Before" }

        try await SelectedLineStoreWatchTests.saveElsewhere(hike.id, in: stage.container) { $0.title = "After" }
        await settleDelegateHop(until: "the record takes the new name") {
            stage.shown.totals?.longest?.title == "After"
        }
    }

    /// Inserts a long hike as the mirroring import would: in a context of its
    /// own, off the main actor, under the import's author.
    @concurrent
    nonisolated private static func insertElsewhere(in container: ModelContainer) async throws -> UUID {
        let context = ModelContext(container)
        context.author = "NSCloudKitMirroringDelegate.import"
        let hike = Hike(title: "Imported", distanceMeters: longMeters, route: Fixture.ridgeRoute)
        context.insert(hike)
        try context.save()
        return hike.id
    }
}

// MARK: - The stage

/// A library on a store of its own, its totals followed while a test runs.
@MainActor
final class ShownTotalsStage {
    /// Where on-disk stores go: emptied once per run, never during one, for
    /// the reason `HikeListElevationStage` gives.
    private static let sandbox: URL = {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "shown-totals", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: root)
        return root
    }()

    let container: ModelContainer
    let shown = ShownTotals()
    private let summing: ShownTotals.Summing
    private let listing: LibraryFollow.Listing
    private var task: Task<Void, Never>?

    var main: ModelContext { container.mainContext }

    init(
        onDisk: Bool = false,
        summing: @escaping ShownTotals.Summing = ShownTotals.sum,
        listing: @escaping LibraryFollow.Listing = LibraryFollow.listRows
    ) throws {
        if onDisk {
            let directory = Self.sandbox.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            container = try ModelContainer.openHikes(
                url: directory.appending(path: "OpenHikes.store"),
                localURL: directory.appending(path: "OpenHikesLocal.store")
            )
        } else {
            container = try Fixture.modelContainer()
        }
        container.mainContext.autosaveEnabled = false
        self.summing = summing
        self.listing = listing
    }

    func start() {
        task = Task { [shown, container, summing, listing] in
            await shown.follow(in: container, calendar: .current, summing: summing, listing: listing)
        }
    }

    func stop() {
        task?.cancel()
    }

    /// Waits until a pass that began after every wake so far has finished:
    /// everything saved by now has been looked at, and summed if it was due.
    func settle() async {
        let woken = shown.wakes
        await settleDelegateHop(until: "a pass has answered every wake so far") { [shown] in
            shown.answeredWakes >= woken
        }
    }
}

/// A sum that fails the first `count` times it is asked, and then sums the
/// library as the app does.
nonisolated final class FailingSums: Sendable {
    private struct SumFailure: Error {}

    private let remaining: Mutex<Int>

    init(count: Int) {
        remaining = Mutex(count)
    }

    @concurrent
    func sum(_ container: ModelContainer, asOf date: Date, calendar: Calendar) async throws -> ShownTotals.Sum {
        let fails = remaining.withLock { remaining in
            defer { remaining = max(0, remaining - 1) }
            return remaining > 0
        }
        if fails { throw SumFailure() }
        return try await ShownTotals.sum(container, asOf: date, calendar: calendar)
    }
}

/// A long hike saved as the first sum begins, after the first pass has
/// listed the library without it, and deleted as the second pass begins to
/// list, before that pass reads anything. Both saves go through the main
/// context, so each wakes the screen.
nonisolated final class PassingHike: Sendable {
    private static let title = "Passing"
    /// Longer than a ridge walk, so the hike is the library's longest.
    private static let longMeters = 5000.0

    private let listings = Mutex(0)
    private let sums = Mutex(0)
    private let deleted = Mutex(false)

    /// Whether the hike has been deleted, and its save has woken the screen.
    var isGone: Bool { deleted.withLock { $0 } }

    @concurrent
    func list(_ container: ModelContainer) async throws -> Set<PersistentIdentifier> {
        if listings.withLock({ $0 += 1; return $0 }) == 2 {
            try await MainActor.run { try Self.delete(in: container.mainContext) }
            deleted.withLock { $0 = true }
        }
        return try await LibraryFollow.listRows(in: container)
    }

    @concurrent
    func sum(_ container: ModelContainer, asOf date: Date, calendar: Calendar) async throws -> ShownTotals.Sum {
        if sums.withLock({ $0 += 1; return $0 }) == 1 {
            try await MainActor.run { try Self.save(in: container.mainContext) }
        }
        return try await ShownTotals.sum(container, asOf: date, calendar: calendar)
    }

    @MainActor
    private static func save(in context: ModelContext) throws {
        _ = Fixture.hike(in: context, title: title) { $0.distanceMeters = longMeters }
        try context.save()
    }

    @MainActor
    private static func delete(in context: ModelContext) throws {
        let passing = title
        for hike in try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.title == passing })) {
            context.delete(hike)
        }
        try context.save()
    }
}
