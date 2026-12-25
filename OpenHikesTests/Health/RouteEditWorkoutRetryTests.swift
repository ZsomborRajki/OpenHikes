//
//  RouteEditWorkoutRetryTests.swift
//  OpenHikesTests
//
//  A replacement whose write failed once the old workout was out: Health
//  held neither, the edited hike stayed saved, and nothing was left to try
//  again (#1716). Now the line is owed until Health has it, and a retry
//  makes the replacement again.
//
//  What a retry must never do is write an older line: not over an edit made
//  since, whether or not the switch was on for it, and not for a hike
//  deleted since. Every retry here is out before in, so the one-workout rule
//  ``RouteEditWorkoutTests`` holds still holds.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Route edit workout retry")
struct RouteEditWorkoutRetryTests {
    private typealias Harness = RouteEditWorkoutHarness

    private static let route = Harness.route
    private static let trimmed = Harness.trimmed

    @Test("a write that failed once the old workout was out is owed, and a retry writes it")
    func aFailedWriteIsRetried() async throws {
        let harness = try Harness()
        try await harness.failedTrim()

        #expect(harness.writer.deletedToReplace == [harness.hike.id])
        #expect(harness.writer.written.map(\.route) == [Self.trimmed])
        #expect(harness.owed.route == Self.trimmed)
        #expect(harness.owed.distanceMeters == 660)

        await harness.retry()

        #expect(harness.writer.deletedToReplace == [harness.hike.id, harness.hike.id], "out before in")
        let request = try #require(harness.writer.written.last)
        #expect(harness.writer.written.count == 2)
        #expect(request.route == Self.trimmed)
        #expect(request.distanceMeters == 660)
        #expect(request.endedAt == Harness.start.addingTimeInterval(6 * 60))
        #expect(harness.owed.distanceMeters == nil)
        #expect(harness.owed.route.isEmpty)

        await harness.retry()
        #expect(harness.writer.written.count == 2, "nothing is owed once Health has it")
    }

    @Test("a replacement that lands owes nothing")
    func aWriteThatLandsOwesNothing() async throws {
        let harness = try Harness()

        try await harness.replace(with: Self.trimmed, distanceMeters: 660)
        await harness.retry()

        #expect(harness.writer.written.map(\.route) == [Self.trimmed])
        #expect(harness.owed.distanceMeters == nil)
        #expect(harness.owed.route.isEmpty)
    }

    @Test("a workout that could not be taken out stays owed, and a retry replaces it")
    func aFailedDeleteIsRetried() async throws {
        let harness = try Harness()
        harness.writer.deleteFailure = .notDetermined
        try await harness.replace(with: Self.trimmed, distanceMeters: 660)
        #expect(harness.writer.written.isEmpty)
        #expect(harness.owed.distanceMeters == 660)

        harness.writer.deleteFailure = nil
        await harness.retry()

        #expect(harness.writer.deletedToReplace.count == 2)
        #expect(harness.writer.written.map(\.route) == [Self.trimmed])
        #expect(harness.owed.distanceMeters == nil)
    }

    /// A revert after the trim's write failed. The revert files its own
    /// line, writes it and owes nothing, so a retry asked for after it has
    /// nothing left to write — not the trim's line over the revert's.
    @Test("an edit made since is the one written, and the older line is not")
    func anEditSinceWinsOverTheOwedLine() async throws {
        let harness = try Harness()
        try await harness.failedTrim()

        try await harness.replace(with: Self.route, distanceMeters: 1100)
        await harness.retry()

        #expect(harness.writer.written.map(\.route) == [Self.trimmed, Self.route])
        #expect(harness.owed.distanceMeters == nil)
    }

    /// A return to the foreground while a revert is still waiting its turn
    /// behind something else of the hike's. The revert's save filed its line
    /// over the trim's; by the retry's turn the revert has written it, and
    /// the trim's must not go back over it.
    @Test("a retry asked for before an edit lands writes what is owed at its turn")
    func aRetryReadsWhatIsOwedAtItsTurn() async throws {
        let harness = try Harness()
        try await harness.failedTrim()
        let gate = TestGate()
        harness.queue.enqueue(for: harness.hike.id) { await gate.wait() }
        await settleDelegateHop(until: "the queue is held up") { gate.isHolding }

        let revert = try RouteEditWorkout.replace(
            harness.hike,
            with: Self.route,
            distanceMeters: 1100,
            through: harness.health
        )
        let retries = RouteEditWorkout.retryOwed(through: harness.health)
        #expect(retries.count == 1, "precondition: a line is owed when the retry is asked for")
        gate.open()
        await revert.value
        for task in retries { await task.value }

        #expect(harness.writer.written.map(\.route) == [Self.trimmed, Self.route])
        #expect(harness.writer.deletedToReplace.count == 2)
        #expect(harness.owed.distanceMeters == nil)
    }

    @Test("an edit with no clock forgets the older line, and a retry writes nothing")
    func anEditWithNoClockForgetsTheOwedLine() async throws {
        let harness = try Harness()
        try await harness.failedTrim()
        let unstamped = Self.route.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude) }

        try await harness.replace(with: unstamped, distanceMeters: 1100)
        await harness.retry()

        #expect(harness.writer.written.map(\.route) == [Self.trimmed])
        #expect(harness.writer.deletedToReplace == [harness.hike.id])
        #expect(harness.owed.distanceMeters == nil)
        #expect(harness.owed.route.isEmpty)
    }

    /// Asked for before the deletion and run after it, which is the order a
    /// return to the foreground and a swipe on the list can come in.
    @Test("a hike deleted since is not written back")
    func aDeletedHikeIsNotWrittenBack() async throws {
        let harness = try Harness()
        try await harness.failedTrim()
        let gate = TestGate()
        harness.queue.enqueue(for: harness.hike.id) { await gate.wait() }
        await settleDelegateHop(until: "the queue is held up") { gate.isHolding }

        let retries = RouteEditWorkout.retryOwed(through: harness.health)
        try HikeDeletion.delete([harness.hike], workouts: harness.writer)
        gate.open()
        for task in retries { await task.value }

        #expect(harness.writer.written.map(\.route) == [Self.trimmed])
        #expect(harness.writer.deletedToReplace.count == 1)
        #expect(RouteEditWorkout.retryOwed(through: harness.health).isEmpty)
    }

    @Test("with the switch off nothing is retried, and the line stays owed for when it is on")
    func theSwitchHoldsTheRetry() async throws {
        let harness = try Harness()
        try await harness.failedTrim()

        harness.defaults.set(false, forKey: SettingsSwitch.saveHikesToHealth.key)
        await harness.retry()
        #expect(harness.writer.written.count == 1)
        #expect(harness.owed.distanceMeters == 660)

        harness.defaults.set(true, forKey: SettingsSwitch.saveHikesToHealth.key)
        await harness.retry()
        #expect(harness.writer.written.map(\.route) == [Self.trimmed, Self.trimmed])
        #expect(harness.owed.distanceMeters == nil)
    }

    /// The review of #1737: the trim's write failed, the hiker turned the
    /// switch off and saved another edit, then turned it back on. That edit
    /// asked Health nothing, and a retry wrote the trim's line over a hike
    /// that held the edit's.
    @Test("an edit saved with the switch off takes the owed line's place")
    func anEditWithTheSwitchOffTakesTheOwedLinesPlace() async throws {
        let harness = try Harness()
        try await harness.failedTrim()
        harness.defaults.set(false, forKey: SettingsSwitch.saveHikesToHealth.key)
        let session = RouteTrimSession()
        await session.load(Self.route)
        session.move(.end, to: session.totalMeters * 0.8)

        #expect(await session.save(to: harness.destination))
        #expect(session.workoutReplacement == nil, "precondition: with the switch off, Health is asked nothing")
        #expect(harness.owed.route == harness.hike.route)

        harness.defaults.set(true, forKey: SettingsSwitch.saveHikesToHealth.key)
        await harness.retry()

        #expect(harness.writer.written.map(\.route) == [Self.trimmed, harness.hike.route])
        #expect(harness.writer.written.last?.distanceMeters == harness.hike.distanceMeters)
        #expect(harness.owed.distanceMeters == nil)
    }

    /// A process that ends between an edit's save and its turn on the
    /// queue still owes the replacement: the line is filed by the save
    /// itself, so the next return to the foreground makes it.
    @Test("an edit's save files its line before Health is asked anything")
    func theSaveFilesTheLine() async throws {
        let harness = try Harness()
        let session = RouteTrimSession()
        await session.load(Self.route)
        session.move(.end, to: session.totalMeters * 0.6)

        #expect(await session.save(to: harness.destination))

        #expect(harness.owed.route == harness.hike.route)
        #expect(harness.owed.distanceMeters == harness.hike.distanceMeters)
        await session.workoutReplacement?.value
        #expect(harness.writer.written.map(\.route) == [harness.hike.route])
        #expect(harness.owed.distanceMeters == nil)
    }

    /// A retry of the trim's line still writing when another edit files its
    /// own. The retry takes off only the line it wrote, so the edit's is
    /// still owed for the turn behind it.
    /// Signing out of iCloud takes the hike and leaves its row, and Health has
    /// a workout the row says is to be replaced. Nothing could be written in
    /// its place.
    @Test("a hike that is missing keeps its workout and what is owed, and a retry replaces it once it is back")
    func aMissingHikeKeepsItsWorkout() async throws {
        let harness = try Harness()
        harness.writer.deleteFailure = .notDetermined
        try await harness.replace(with: Self.trimmed, distanceMeters: 660)
        harness.writer.deleteFailure = nil
        try #require(harness.writer.deletedToReplace.count == 1)
        let context = harness.container.mainContext
        let hikeID = harness.hike.id
        context.delete(harness.hike)
        try context.save()

        await harness.retry()

        #expect(harness.writer.deletedToReplace.count == 1, "the old workout is still in Health")
        #expect(HikeLocalState.existing(for: hikeID, in: ModelContext(harness.container))?.owedWorkoutFiling != nil)

        Fixture.hike(in: context, route: Self.trimmed).id = hikeID
        try context.save()
        await harness.retry()

        #expect(harness.writer.deletedToReplace.count == 2)
        #expect(harness.writer.written.map(\.route) == [Self.trimmed])
    }

    @Test("a hike that goes missing while Health is writing still owes its line")
    func aHikeMissingDuringTheWriteStaysOwed() async throws {
        let harness = try Harness()
        try await harness.failedTrim()
        let held = GatedWriter(harness.writer)
        let context = harness.container.mainContext
        let hikeID = harness.hike.id

        let retries = RouteEditWorkout.retryOwed(through: harness.health(writing: held))
        await settleDelegateHop(until: "the write is held") { held.gate.isHolding }
        context.delete(harness.hike)
        try context.save()
        held.gate.open()
        for task in retries { await task.value }

        #expect(harness.writer.deleted == [hikeID], "taken back out of Health")
        #expect(HikeLocalState.existing(for: hikeID, in: ModelContext(harness.container))?.owedWorkoutFiling != nil)
    }

    @Test("a line filed while an older one is being written stays owed")
    func aNewerFilingOutlivesAnOlderWrite() async throws {
        let harness = try Harness()
        try await harness.failedTrim()
        let held = GatedWriter(harness.writer)
        let health = harness.health(writing: held)

        let retries = RouteEditWorkout.retryOwed(through: health)
        await settleDelegateHop(until: "the older line's write is held") { held.gate.isHolding }
        let edit = try RouteEditWorkout.replace(harness.hike, with: Self.route, distanceMeters: 1100, through: health)
        held.gate.open()
        for task in retries { await task.value }
        await edit.value

        #expect(harness.writer.written.map(\.route) == [Self.trimmed, Self.trimmed, Self.route])
        #expect(harness.writer.deletedToReplace.count == 3, "out before in, every time")
        #expect(harness.owed.distanceMeters == nil)
    }

    @Test("an edit the store refuses leaves the owed line as it was")
    func aRefusedEditLeavesTheOwedLine() async throws {
        let harness = try Harness()
        try await harness.failedTrim()
        let session = RouteTrimSession()
        await session.load(Self.route)
        session.move(.end, to: session.totalMeters * 0.8)
        var destination = harness.destination
        destination.save = { _ in throw Refused() }

        #expect(await !session.save(to: destination))
        // What the context's next save, an autosave or a rename, writes.
        try harness.container.mainContext.save()

        #expect(harness.owed.route == Self.trimmed)
        #expect(harness.owed.distanceMeters == 660)
        await harness.retry()
        #expect(harness.writer.written.map(\.route) == [Self.trimmed, Self.trimmed])
    }

    private struct Refused: Error {}

    /// The stub, with every write held at a gate until a suite opens it.
    @MainActor
    private final class GatedWriter: HikeWorkoutWriting {
        let gate = TestGate()
        private let stub: StubWorkoutWriter

        init(_ stub: StubWorkoutWriter) {
            self.stub = stub
        }

        func write(_ request: HikeWorkoutRequest) async throws {
            await gate.wait()
            try await stub.write(request)
        }

        func deleteWorkout(of hikeID: UUID) async throws {
            try await stub.deleteWorkout(of: hikeID)
        }

        func deleteWorkoutToReplace(of hikeID: UUID) async throws {
            try await stub.deleteWorkoutToReplace(of: hikeID)
        }
    }
}

private extension RouteEditWorkoutHarness {
    static let trimmedMeters: Double = 660

    /// What the hike's sidecar holds owed, as the store has it: the
    /// line, and its distance while one is filed.
    var owed: (route: [RouteCoordinate], distanceMeters: Double?) {
        let state = HikeLocalState.existing(for: hike.id, in: ModelContext(container))
        let distance = state?.owedWorkoutFiling == nil ? nil : state?.owedWorkoutDistanceMeters
        return (state?.owedWorkoutRoute ?? [], distance)
    }

    /// An edit's replacement, waited for.
    func replace(with route: [RouteCoordinate], distanceMeters: Double) async throws {
        try await RouteEditWorkout.replace(hike, with: route, distanceMeters: distanceMeters, through: health).value
    }

    /// What a return to the foreground makes, waited for.
    func retry() async {
        for task in RouteEditWorkout.retryOwed(through: health) {
            await task.value
        }
    }

    /// A trim whose old workout came out and whose new one Health would
    /// not take.
    func failedTrim() async throws {
        writer.failure = .notDetermined
        try await replace(with: Self.trimmed, distanceMeters: Self.trimmedMeters)
        writer.failure = nil
    }
}
