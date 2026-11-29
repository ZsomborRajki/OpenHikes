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
//  since, and not for a hike deleted since. Every retry here is out before
//  in, so the one-workout rule ``RouteEditWorkoutTests`` holds still holds.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Route edit workout retry")
struct RouteEditWorkoutRetryTests {
    private static let start = Date(timeIntervalSince1970: 1_750_000_000)

    private static let route: [RouteCoordinate] = (0..<11).map { index in
        RouteCoordinate(
            latitude: 47.63 + Double(index) * 0.001,
            longitude: 12.86,
            elevation: 600 + Double(index) * 5,
            timestamp: start.addingTimeInterval(Double(index) * 60)
        )
    }

    private static let trimmed = Array(route[0...6])

    /// A hike this phone wrote to Health, with the switch on.
    private struct Harness {
        let container: ModelContainer
        let hike: Hike
        let writer = StubWorkoutWriter()
        let queue = HikeWorkoutQueue()
        let defaults: UserDefaults

        var health: RouteEditWorkout.Health {
            RouteEditWorkout.Health(writer: writer, queue: queue, container: container, defaults: defaults) { .idle }
        }

        /// What the hike's sidecar holds owed, as the store has it.
        var owed: (route: [RouteCoordinate], distanceMeters: Double?) {
            let state = HikeLocalState.existing(for: hike.id, in: ModelContext(container))
            return (state?.owedWorkoutRoute ?? [], state?.owedWorkoutDistanceMeters)
        }

        init() throws {
            container = try Fixture.modelContainer()
            hike = Fixture.hike(in: container.mainContext, route: RouteEditWorkoutRetryTests.route)
            defaults = try #require(UserDefaults(suiteName: "RouteEditWorkoutRetryTests-\(UUID().uuidString)"))
            defaults.set(true, forKey: SettingsKey.savesHikesToHealth)
            HikeLocalState.forHike(hike.id, in: container.mainContext).wroteToHealth = true
            try container.mainContext.save()
        }

        /// An edit's replacement, waited for.
        func replace(with route: [RouteCoordinate], distanceMeters: Double) async {
            await RouteEditWorkout.replace(
                of: hike.id,
                with: route,
                distanceMeters: distanceMeters,
                through: health
            ).value
        }

        /// What a return to the foreground makes, waited for.
        func retry() async {
            for task in RouteEditWorkout.retryOwed(through: health) {
                await task.value
            }
        }

        /// A trim whose old workout came out and whose new one Health would
        /// not take.
        func failedTrim() async {
            writer.failure = .unavailable
            await replace(with: RouteEditWorkoutRetryTests.trimmed, distanceMeters: 660)
            writer.failure = nil
        }
    }

    @Test("a write that failed once the old workout was out is owed, and a retry writes it")
    func aFailedWriteIsRetried() async throws {
        let harness = try Harness()
        await harness.failedTrim()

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
        #expect(request.endedAt == Self.start.addingTimeInterval(6 * 60))
        #expect(harness.owed.distanceMeters == nil)
        #expect(harness.owed.route.isEmpty)

        await harness.retry()
        #expect(harness.writer.written.count == 2, "nothing is owed once Health has it")
    }

    @Test("a replacement that lands owes nothing")
    func aWriteThatLandsOwesNothing() async throws {
        let harness = try Harness()

        await harness.replace(with: Self.trimmed, distanceMeters: 660)
        await harness.retry()

        #expect(harness.writer.written.map(\.route) == [Self.trimmed])
        #expect(harness.owed.distanceMeters == nil)
        #expect(harness.owed.route.isEmpty)
    }

    @Test("a workout that could not be taken out stays owed, and a retry replaces it")
    func aFailedDeleteIsRetried() async throws {
        let harness = try Harness()
        harness.writer.deleteFailure = .unavailable
        await harness.replace(with: Self.trimmed, distanceMeters: 660)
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
        await harness.failedTrim()

        await harness.replace(with: Self.route, distanceMeters: 1100)
        await harness.retry()

        #expect(harness.writer.written.map(\.route) == [Self.trimmed, Self.route])
        #expect(harness.owed.distanceMeters == nil)
    }

    /// A return to the foreground while a revert is still waiting its turn
    /// behind something else of the hike's. When the retry is asked for,
    /// the trim's line is the one owed; by its turn the revert has written
    /// its own, and the trim's must not go back over it.
    @Test("a retry asked for before an edit lands writes what is owed at its turn")
    func aRetryReadsWhatIsOwedAtItsTurn() async throws {
        let harness = try Harness()
        await harness.failedTrim()
        let gate = Gate()
        harness.queue.enqueue(for: harness.hike.id) { await gate.pass() }
        await gate.untilWaiting()

        let revert = RouteEditWorkout.replace(
            of: harness.hike.id,
            with: Self.route,
            distanceMeters: 1100,
            through: harness.health
        )
        let retries = RouteEditWorkout.retryOwed(through: harness.health)
        #expect(retries.count == 1, "precondition: the trim's line is owed when the retry is asked for")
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
        await harness.failedTrim()
        let unstamped = Self.route.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude) }

        await harness.replace(with: unstamped, distanceMeters: 1100)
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
        await harness.failedTrim()
        let gate = Gate()
        harness.queue.enqueue(for: harness.hike.id) { await gate.pass() }
        await gate.untilWaiting()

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
        await harness.failedTrim()

        harness.defaults.set(false, forKey: SettingsKey.savesHikesToHealth)
        await harness.retry()
        #expect(harness.writer.written.count == 1)
        #expect(harness.owed.distanceMeters == 660)

        harness.defaults.set(true, forKey: SettingsKey.savesHikesToHealth)
        await harness.retry()
        #expect(harness.writer.written.map(\.route) == [Self.trimmed, Self.trimmed])
        #expect(harness.owed.distanceMeters == nil)
    }

    /// Holds whatever passes it until a suite opens it.
    @MainActor
    private final class Gate {
        private var isOpen = false
        private var isWaiting = false
        private var waiter: CheckedContinuation<Void, Never>?
        private var watcher: CheckedContinuation<Void, Never>?

        func pass() async {
            guard !isOpen else { return }
            isWaiting = true
            watcher?.resume()
            watcher = nil
            await withCheckedContinuation { waiter = $0 }
        }

        /// Returns once something is waiting at the gate.
        func untilWaiting() async {
            guard !isWaiting else { return }
            await withCheckedContinuation { watcher = $0 }
        }

        func open() {
            isOpen = true
            waiter?.resume()
            waiter = nil
        }
    }
}
