//
//  ShownTotalsTests.swift
//  OpenHikesTests
//
//  *Totals* stays true to the library while it is up, and sums it again only
//  for a save its figures read (#1704). See `ShownLibrary.swift`.
//
//  These hold the class *Totals* and *History* share to every rule about when
//  the library is read again; `ShownHistoryTests` holds the history to the
//  same class. Sums are counted by ``ShownLibrary/reads``, so "summed
//  nothing" is a number rather than a timing, and a pass that sums nothing is
//  waited for by the wakes it answered (``ShownLibraryStage/settle()``). A save through the main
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
        let stage = try ShownLibraryStage(reading: LibraryTotals.read)
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the empty library is summed") { stage.shown.value != nil }
        #expect(stage.shown.value?.allTime.outings == 0, "the screen says what would count")

        let hike = Fixture.hike(in: stage.main, title: "First")
        try stage.main.save()
        await settleDelegateHop(until: "the first hike is counted") { stage.shown.value?.allTime.outings == 1 }
        #expect(stage.shown.value?.longest?.outing.hikeID == hike.id)
    }

    @Test("a hike deleted while the screen is up leaves its figures and its record")
    func aDeletedHikeLeaves() async throws {
        let stage = try ShownLibraryStage(reading: LibraryTotals.read)
        let kept = Fixture.hike(in: stage.main, title: "Kept")
        let deleted = Fixture.hike(in: stage.main, title: "Deleted") { $0.distanceMeters = Self.longMeters }
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "both hikes are counted") { stage.shown.value?.allTime.outings == 2 }
        #expect(stage.shown.value?.longest?.outing.hikeID == deleted.id)

        stage.main.delete(deleted)
        try stage.main.save()
        await settleDelegateHop(until: "the deleted hike is no longer counted") {
            stage.shown.value?.allTime.outings == 1
        }
        #expect(stage.shown.value?.longest?.outing.hikeID == kept.id, "a record does not open a hike that is gone")
    }

    /// A recording's draft, a place and the device-local store are each saved
    /// while the figures stay as they were. The draft finishing is what says
    /// the screen was listening all along.
    @Test("a save the figures do not read sums nothing")
    func anUnrelatedSaveSumsNothing() async throws {
        let stage = try ShownLibraryStage(reading: LibraryTotals.read)
        let hike = Fixture.hike(in: stage.main, title: "Counted")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is summed") { stage.shown.value?.allTime.outings == 1 }
        await stage.settle()
        let summed = stage.shown.reads

        let draft = Fixture.hike(in: stage.main, title: "Draft", route: []) { $0.isRecording = true }
        try stage.main.save()
        await stage.settle()
        stage.main.insert(TrailPoint(hikeID: hike.id, place: TrailPlace(latitude: 37.331, longitude: -122.03)))
        try stage.main.save()
        await stage.settle()
        hike.autoSavedTileKeys = ["osm_carto/15/5279/12706"]
        try stage.main.save()
        await stage.settle()
        #expect(stage.shown.reads == summed)

        draft.replaceRoute(with: Fixture.ridgeRoute)
        draft.isRecording = false
        try stage.main.save()
        await settleDelegateHop(until: "the finished recording is counted") {
            stage.shown.value?.allTime.outings == 2
        }
        #expect(stage.shown.reads == summed + 1)
    }

    /// iCloud brings a recording and its own walk separately, and that walk is
    /// the only clock of a line *Edit Route* turned round.
    @Test("a recording's own walk that arrives after its hike gives it its clock, and sums nothing after that")
    func aRecordingsOwnWalkArrivesLate() async throws {
        let stage = try ShownLibraryStage(reading: LibraryTotals.read)
        let line = Fixture.ridgeRoute.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        let hike = Fixture.hike(in: stage.main, title: "Turned round", route: line)
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is summed") { stage.shown.value != nil }
        #expect(stage.shown.value?.allTime.outings == 0, "a line with no clock is no outing")

        // Its row alone: with `hike` set, the hike would be saved as well.
        let own = HikeWalk.recorded(
            hikeID: hike.id,
            startedAt: .now.addingTimeInterval(-7200),
            endedAt: .now.addingTimeInterval(-3600),
            activeSeconds: 3000,
            routeLengthMeters: hike.distanceMeters,
            route: line
        )
        stage.main.insert(try #require(own))
        try stage.main.save()
        await settleDelegateHop(until: "the recording is counted") { stage.shown.value?.allTime.outings == 1 }
        await stage.settle()
        let summed = stage.shown.reads

        _ = Fixture.hike(in: stage.main, title: "Draft", route: []) { $0.isRecording = true }
        try stage.main.save()
        await stage.settle()
        #expect(stage.shown.reads == summed)
    }

    /// The sum reads the store after the listing that decided to sum, so a
    /// hike can be saved between the two and deleted before the next pass
    /// lists: in neither listing, but in the figures, which only the rows the
    /// sum read can say.
    @Test("a hike the sum read and that was deleted before the next listing leaves the figures")
    func aHikeOnlyTheSumReadLeaves() async throws {
        let passing = PassingHike()
        let stage = try ShownLibraryStage(reading: passing.sum, listing: passing.list)
        let kept = Fixture.hike(in: stage.main, title: "Kept")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the passing hike has been saved and deleted") { passing.isGone }
        await stage.settle()
        #expect(stage.shown.value?.allTime.outings == 1)
        #expect(stage.shown.value?.longest?.outing.hikeID == kept.id, "a record does not open a hike that is gone")
    }

    /// The owed sum is made by whatever wakes the screen next, here a draft's
    /// save, which would otherwise sum nothing.
    @Test("a sum that failed shows the failure, and the next save sums again")
    func aFailedSumIsOwed() async throws {
        let failures = FailingLibraryReads(LibraryTotals.read)
        let stage = try ShownLibraryStage(reading: failures.read)
        _ = Fixture.hike(in: stage.main, title: "Counted")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the failure is shown") { stage.shown.couldNotRead }
        #expect(stage.shown.value == nil, "nothing is summed from half a read")

        failures.recover()
        _ = Fixture.hike(in: stage.main, title: "Draft", route: []) { $0.isRecording = true }
        try stage.main.save()
        await settleDelegateHop(until: "the library is summed again") { stage.shown.value?.allTime.outings == 1 }
        #expect(!stage.shown.couldNotRead)
    }

    /// Two follows of one set of figures, the earlier in the middle of a sum
    /// it began before a save.
    @Test("a sum an earlier follow began does not replace the figures of the one after it")
    func onlyTheLastFollowShows() async throws {
        let held = HeldLibraryReads(LibraryTotals.read)
        let listings = CountedLibraryListings()
        let stage = try ShownLibraryStage(reading: LibraryTotals.read)
        _ = Fixture.hike(in: stage.main, title: "First")
        try stage.main.save()
        let earlier = stage.follow(reading: held.read, listing: listings.list)
        defer {
            earlier.cancel()
            stage.stop()
            held.gate.open()
        }
        await settleDelegateHop(until: "the earlier sum holds the library as it was") { held.gate.waiting == 1 }

        _ = Fixture.hike(in: stage.main, title: "Second")
        try stage.main.save()
        stage.start()
        await settleDelegateHop(until: "the later follow counts both hikes") {
            stage.shown.value?.allTime.outings == 2
        }
        let listed = listings.calls

        held.gate.release()
        await settleDelegateHop(until: "the earlier follow has dealt with its sum") { listings.calls > listed }
        #expect(stage.shown.value?.allTime.outings == 2, "the library as it was is not put back")
        #expect(!stage.shown.couldNotRead)
    }

    /// The second count is what says the counter was listening all along.
    @Test("a sum that finds the same figures redraws nothing")
    func theSameFiguresRedrawNothing() async throws {
        let stage = try ShownLibraryStage(reading: LibraryTotals.read)
        let hike = Fixture.hike(in: stage.main, title: "Counted")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is summed") { stage.shown.value != nil }
        await stage.settle()
        let summed = stage.shown.reads
        let shown = stage.shown
        let redraws = ObservationCounter { _ = shown.value }

        hike.tintHex = "#123456"
        try stage.main.save()
        await stage.settle()
        await redraws.settle()
        #expect(stage.shown.reads > summed)
        #expect(redraws.count == 0)

        hike.title = "Renamed"
        try stage.main.save()
        await settleDelegateHop(until: "the new name is drawn") { redraws.count == 1 }
    }

    /// A hike reaching this device from the hiker's other one: another
    /// context's insert, which only the store's remote change tells of.
    @Test("a hike saved elsewhere is counted")
    func aHikeSavedElsewhereIsCounted() async throws {
        let stage = try ShownLibraryStage(reading: LibraryTotals.read, onDisk: true)
        let first = Fixture.hike(in: stage.main, title: "First")
        try await RemoteChangeLog.save(stage.main, settling: first)
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is summed") { stage.shown.value?.allTime.outings == 1 }

        let imported = try await Self.insertElsewhere(in: stage.container)
        await settleDelegateHop(until: "the imported hike is counted") { stage.shown.value?.allTime.outings == 2 }
        #expect(stage.shown.value?.longest?.outing.hikeID == imported)
    }

    /// An edit mirrored in from the hiker's other device: another context's
    /// save of a counted row, which only the store's history names.
    @Test("a hike renamed elsewhere is summed again")
    func aHikeRenamedElsewhereIsSummedAgain() async throws {
        let stage = try ShownLibraryStage(reading: LibraryTotals.read, onDisk: true)
        let hike = Fixture.hike(in: stage.main, title: "Before")
        try await RemoteChangeLog.save(stage.main, settling: hike)
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is summed") { stage.shown.value?.longest?.title == "Before" }

        try await SelectedLineStoreWatchTests.saveElsewhere(hike.id, in: stage.container) { $0.title = "After" }
        await settleDelegateHop(until: "the record takes the new name") {
            stage.shown.value?.longest?.title == "After"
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
        return try await LibraryTotalsSweep.listRows(in: container)
    }

    @concurrent
    func sum(
        _ container: ModelContainer,
        asOf date: Date,
        calendar: Calendar
    ) async throws -> ShownLibrary<LibraryTotals>.Read {
        if sums.withLock({ $0 += 1; return $0 }) == 1 {
            try await MainActor.run { try Self.save(in: container.mainContext) }
        }
        return try await LibraryTotals.read(container, asOf: date, calendar: calendar)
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
