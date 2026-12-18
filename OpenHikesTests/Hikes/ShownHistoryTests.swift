//
//  ShownHistoryTests.swift
//  OpenHikesTests
//
//  The library's *History* stays true to the library while its list is up,
//  and reads it again only for a save its rows read. See `ShownHistory.swift`.
//
//  The passes are `LibraryFollow`'s, which `ShownTotalsTests` holds to every
//  rule about when the library is read again. These hold the history to
//  making them: it fills in, it follows a walk and a deletion, it leaves an
//  unrelated save alone, and a read that failed is owed.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@Suite("Shown history")
struct ShownHistoryTests {
    @Test("the switch is off until the hiker turns it on")
    func theSwitchStartsOff() {
        #expect(!ShownHistory().isOn)
    }

    @Test("an empty library's history fills in when its first hike is saved")
    func anEmptyLibraryFillsIn() async throws {
        let stage = try ShownHistoryStage()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the empty library is read") { stage.shown.history != nil }
        #expect(stage.shown.history?.isEmpty == true, "the list says what would count")

        let hike = Fixture.hike(in: stage.main, title: "First")
        try stage.main.save()
        await settleDelegateHop(until: "the first hike is listed") { stage.shown.history?.count == 1 }
        #expect(stage.entries.first?.hikeID == hike.id)
        #expect(stage.entries.first?.walk == nil)
    }

    @Test("a walk that ends while the list is up joins it, and goes with its trail")
    func aWalkJoinsAndLeaves() async throws {
        let stage = try ShownHistoryStage()
        let trail = Fixture.hike(in: stage.main, title: "Trail")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the trail's own clock is listed") { stage.shown.history?.count == 1 }

        let walk = HikeWalk(
            hikeID: trail.id,
            startedAt: .now.addingTimeInterval(-7200),
            endedAt: .now.addingTimeInterval(-3600),
            activeSeconds: 3000,
            coveredIntervals: [0, 500],
            furthestDistanceMeters: 500,
            routeDistanceMeters: 1000,
            endReason: .ended
        )
        walk.hike = trail
        stage.main.insert(walk)
        try stage.main.save()
        await settleDelegateHop(until: "the walk is listed") { stage.shown.history?.count == 2 }
        let listed = try #require(stage.entries.first { $0.walk != nil })
        #expect(listed.walk?.id == walk.id)
        #expect(listed.walk?.coveredFraction == 0.5)
        #expect(listed.hikeID == trail.id)

        stage.main.delete(trail)
        try stage.main.save()
        await settleDelegateHop(until: "the trail's rows are gone") { stage.shown.history?.isEmpty == true }
    }

    /// A recording's draft and a place are each saved while the list stays
    /// as it was. The draft finishing says the list was listening all along.
    @Test("a save the rows do not read reads nothing")
    func anUnrelatedSaveReadsNothing() async throws {
        let stage = try ShownHistoryStage()
        let hike = Fixture.hike(in: stage.main, title: "Listed")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the library is read") { stage.shown.history?.count == 1 }
        await stage.settle()
        let read = stage.shown.reads

        let draft = Fixture.hike(in: stage.main, title: "Draft", route: []) { $0.isRecording = true }
        try stage.main.save()
        await stage.settle()
        stage.main.insert(TrailPoint(hikeID: hike.id, place: TrailPlace(latitude: 37.331, longitude: -122.03)))
        try stage.main.save()
        await stage.settle()
        #expect(stage.shown.reads == read)

        draft.replaceRoute(with: Fixture.ridgeRoute)
        draft.isRecording = false
        try stage.main.save()
        await settleDelegateHop(until: "the finished recording is listed") { stage.shown.history?.count == 2 }
        #expect(stage.shown.reads == read + 1)
    }

    /// The owed read is made by whatever wakes the list next, here a draft's
    /// save, which would otherwise read nothing.
    @Test("a read that failed shows the failure, and the next save reads again")
    func aFailedReadIsOwed() async throws {
        let failures = FailingHistoryReads(count: 1)
        let stage = try ShownHistoryStage(reading: failures.read)
        _ = Fixture.hike(in: stage.main, title: "Listed")
        try stage.main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the failure is shown") { stage.shown.couldNotRead }
        #expect(stage.shown.history == nil, "a library that could not be read is not an empty one")

        _ = Fixture.hike(in: stage.main, title: "Draft", route: []) { $0.isRecording = true }
        try stage.main.save()
        await settleDelegateHop(until: "the owed read lands") { stage.shown.history?.count == 1 }
        #expect(!stage.shown.couldNotRead)
    }

    @Test("the history read last is kept while nothing follows the library")
    func theHistoryIsKeptBetweenFollows() async throws {
        let stage = try ShownHistoryStage()
        _ = Fixture.hike(in: stage.main, title: "Listed")
        try stage.main.save()
        stage.start()
        await settleDelegateHop(until: "the library is read") { stage.shown.history?.count == 1 }
        stage.stop()
        await stage.finished()
        #expect(stage.shown.history?.count == 1, "the list comes back as it was, and is then read again")
    }
}

/// A library on a store of its own, its history followed while a test runs.
@MainActor
final class ShownHistoryStage {
    let container: ModelContainer
    let shown = ShownHistory()
    private let reading: ShownHistory.Reading
    private var task: Task<Void, Never>?

    var main: ModelContext { container.mainContext }

    /// Every row the history shows, newest first.
    var entries: [LibraryHistory.Entry] { shown.history?.months.flatMap(\.entries) ?? [] }

    init(reading: @escaping ShownHistory.Reading = ShownHistory.read) throws {
        container = try Fixture.modelContainer()
        container.mainContext.autosaveEnabled = false
        self.reading = reading
    }

    func start() {
        task = follow(reading: reading)
    }

    /// One more list following the same history, as a rotation makes one
    /// beside the list it is replacing. The caller cancels it.
    func follow(
        reading: @escaping ShownHistory.Reading = ShownHistory.read,
        listing: @escaping LibraryFollow.Listing = LibraryFollow.listRows
    ) -> Task<Void, Never> {
        Task { [shown, container] in
            await shown.follow(in: container, calendar: .current, reading: reading, listing: listing)
        }
    }

    func stop() {
        task?.cancel()
    }

    /// Waits for the follow to end, once it has been stopped.
    func finished() async {
        await task?.value
    }

    /// Waits until a pass that began after every wake so far has finished:
    /// everything saved by now has been looked at, and read if it was due.
    func settle() async {
        let woken = shown.wakes
        await settleDelegateHop(until: "a pass has answered every wake so far") { [shown] in
            shown.answeredWakes >= woken
        }
    }
}

/// A read that fails the first `count` times it is asked, and then reads
/// the library as the app does.
nonisolated final class FailingHistoryReads: Sendable {
    private struct ReadFailure: Error {}

    private let remaining: Mutex<Int>

    init(count: Int) {
        remaining = Mutex(count)
    }

    @concurrent
    func read(_ container: ModelContainer, asOf date: Date, calendar: Calendar) async throws -> ShownHistory.Read {
        let fails = remaining.withLock { remaining in
            defer { remaining = max(0, remaining - 1) }
            return remaining > 0
        }
        if fails { throw ReadFailure() }
        return try await ShownHistory.read(container, asOf: date, calendar: calendar)
    }
}
