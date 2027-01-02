//
//  HealthWorkoutRetryTests.swift
//  OpenHikesTests
//
//  A first write made again, by the real writer over a scripted Health
//  store (#1990).
//
//  The stub the export suites use can fail a write, but it cannot be a
//  Health store that kept part of one, or one that holds a whole workout
//  this process never heard back about. Against those, a retry has to end
//  with one workout, one distance and one route, every one of them carrying
//  the hike's identifier, which is the workout's identity. And a question
//  the system could not put is asked again at the retry rather than read as
//  the hiker's refusal.
//

import Foundation
import HealthKit
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

@MainActor
@Suite("Health workout retry")
struct HealthWorkoutRetryTests {
    private static let workout = HKObjectType.workoutType()
    private static let route = HKSeriesType.workoutRoute()
    private static let distance = HKQuantityType(.distanceWalkingRunning)

    /// Health refused the finish, and the take-back of the distance it had
    /// already saved.
    @Test("a first write that left its distance behind is made again as one workout")
    func aPartWrittenWorkoutConverges() async throws {
        let store = ScriptedHealthStore()
        store.failing = .finish
        store.refusesDeleting = [Self.distance]
        let harness = try Harness(store: store)

        let saved = try await harness.arrive()
        #expect(store.heldTypes == [Self.distance], "precondition: the failed write left its distance")
        #expect(harness.isOwed(saved.hikeID))

        store.failing = nil
        store.refusesDeleting = []
        await harness.retry()

        Self.expectOneWorkout(in: store, of: saved.hikeID)
        #expect(!harness.isOwed(saved.hikeID))
    }

    /// Health took the whole write, and the process ended before it could
    /// file that it had: the line is still owed, and the retry must not add
    /// a second workout beside the first. The write goes through the
    /// export's, which marks the hike first, as every write the app makes.
    @Test("a write this process never came back from is made again as one workout")
    func anUnfinishedWriteConverges() async throws {
        let store = ScriptedHealthStore()
        let harness = try Harness(store: store)
        let outcome = await WatchWalkImport.store(harness.walk, in: harness.container, owingHealth: true)
        let saved = try Harness.saved(outcome)
        let written = await HikeWorkoutExport.write(
            harness.request(for: saved),
            with: harness.writer,
            filingInto: harness.container
        )
        #expect(written == .written)
        #expect(store.held.count == 3, "precondition: Health holds the whole write")

        await harness.retry()

        Self.expectOneWorkout(in: store, of: saved.hikeID)
        #expect(!harness.isOwed(saved.hikeID))
    }

    /// A first write from an arrival in the background, where the question
    /// could not be put. Read as a refusal, the walk was lost for good; it
    /// is asked again when the app is in front.
    @Test("a hiker the system could not ask is asked at the retry")
    func anUnansweredQuestionIsAskedAgain() async throws {
        let store = ScriptedHealthStore()
        store.isUnanswered = true
        let harness = try Harness(store: store)

        let saved = try await harness.arrive()
        #expect(store.requests == 1)
        #expect(store.held.isEmpty)
        #expect(harness.isOwed(saved.hikeID), "a question still open is no refusal")

        store.grantsWhenAsked = true
        await harness.retry()

        #expect(store.requests == 2)
        #expect(store.deletions.isEmpty, "nothing of this app's can be in Health before it was let write")
        Self.expectOneWorkout(in: store, of: saved.hikeID)
        #expect(!harness.isOwed(saved.hikeID))
    }

    @Test("a hiker who refused is not asked again, and owes nothing")
    func aRefusalIsNotRetried() async throws {
        let store = ScriptedHealthStore()
        store.refusesSharing = [Self.workout]
        let harness = try Harness(store: store)

        let saved = try await harness.arrive()
        await harness.retry()

        #expect(store.buildersMade == 0)
        #expect(store.deletions.isEmpty)
        #expect(!harness.isOwed(saved.hikeID))
    }

    /// The coordinator saves a walk owing Health, then sends its receipt and
    /// waits on the republish before the export takes its turn. A return to
    /// the foreground in that window retries first, and here that retry
    /// fails with its distance left behind, so the line stays owed. The
    /// export has no delete before it: made then, it was a second copy.
    @Test("a first write a failed retry came ahead of is left to the next retry")
    func aFirstWriteBehindAFailedRetryWaits() async throws {
        let store = ScriptedHealthStore()
        let harness = try Harness(store: store)
        let outcome = await WatchWalkImport.store(harness.walk, in: harness.container, owingHealth: true)
        let saved = try Harness.saved(outcome)

        store.failing = .finish
        store.refusesDeleting = [Self.distance]
        await harness.retry()
        #expect(store.heldTypes == [Self.distance], "precondition: the retry left its distance")
        store.failing = nil
        store.refusesDeleting = []

        await harness.export.export(harness.walk, after: outcome)
        #expect(store.heldTypes == [Self.distance], "nothing is written beside what the retry left")
        #expect(harness.isOwed(saved.hikeID))

        await harness.retry()
        Self.expectOneWorkout(in: store, of: saved.hikeID)
        #expect(!harness.isOwed(saved.hikeID))
    }

    /// A walk whose export never ran, the process having ended behind its
    /// receipt, and whose hiker has since said no. Nothing of this app's is
    /// in Health for it, so the retry asks the write, whose refusal forgets
    /// the line, rather than a delete refused at every return to the front.
    @Test("a line Health was never asked for is forgotten once the hiker says no")
    func aRefusalForgetsALineNeverAskedFor() async throws {
        let store = ScriptedHealthStore()
        store.refusesSharing = [Self.workout]
        let harness = try Harness(store: store)
        let outcome = await WatchWalkImport.store(harness.walk, in: harness.container, owingHealth: true)
        let saved = try Harness.saved(outcome)

        await harness.retry()

        #expect(store.deletions.isEmpty)
        #expect(store.buildersMade == 0)
        #expect(!harness.isOwed(saved.hikeID))
    }

    /// What a failed write left cannot be taken out while the hiker says no,
    /// so its line waits, as an edit's does, and is made whole once they let
    /// it.
    @Test("a line whose write left part of itself waits while the hiker says no")
    func aRefusalLeavesAPartWrittenLineOwed() async throws {
        let store = ScriptedHealthStore()
        store.failing = .finish
        store.refusesDeleting = [Self.distance]
        let harness = try Harness(store: store)
        let saved = try await harness.arrive()
        store.failing = nil
        store.refusesDeleting = []

        store.refusesSharing = [Self.workout]
        await harness.retry()
        #expect(store.heldTypes == [Self.distance])
        #expect(harness.isOwed(saved.hikeID))

        store.refusesSharing = []
        await harness.retry()
        Self.expectOneWorkout(in: store, of: saved.hikeID)
        #expect(!harness.isOwed(saved.hikeID))
    }

    /// A trek of more days than Health takes in one workout. Left owed, it
    /// would be tried at every return to the front.
    @Test("a line too long for Health is forgotten after one retry")
    func aLineTooLongIsForgotten() async throws {
        let store = ScriptedHealthStore()
        let trek = WatchWalkImportTests.Fixture.pausedWalk(pausedSeconds: 5 * 24 * 60 * 60)
        let harness = try Harness(store: store, walk: trek)
        let outcome = await WatchWalkImport.store(harness.walk, in: harness.container, owingHealth: true)
        let saved = try Harness.saved(outcome)
        try #require(harness.isOwed(saved.hikeID))

        await harness.retry()

        #expect(store.held.isEmpty)
        #expect(!harness.isOwed(saved.hikeID))
    }

    /// One workout, one distance and one route, all of them the hike's.
    private static func expectOneWorkout(in store: ScriptedHealthStore, of hikeID: UUID) {
        #expect(store.held.count { $0.type == workout } == 1, "Health holds \(store.heldTypes)")
        #expect(store.held.count { $0.type == distance } == 1, "Health holds \(store.heldTypes)")
        #expect(store.held.count { $0.type == route } == 1, "Health holds \(store.heldTypes)")
        #expect(store.held.allSatisfy { $0.tag == hikeID.uuidString })
    }

    // MARK: - Harness

    /// A walk from the watch, saved and written as the coordinator does,
    /// through the real writer over `store`, with the switch on.
    @MainActor
    private struct Harness {
        let container: ModelContainer
        let writer: HealthKitWorkoutWriter
        let queue = HikeWorkoutQueue()
        let defaults: UserDefaults
        let walk: WatchRecordedWalk

        init(
            store: ScriptedHealthStore,
            walk: WatchRecordedWalk = WatchWalkImportTests.Fixture.walk()
        ) throws {
            self.walk = walk
            container = try Fixture.modelContainer()
            writer = HealthKitWorkoutWriter(store: store)
            defaults = Scratch.defaults()
            defaults.set(true, forKey: SettingsSwitch.saveHikesToHealth.key)
        }

        var health: HikeWorkoutAccess {
            HikeWorkoutAccess(writer: writer, queue: queue, container: container, defaults: defaults) { .idle }
        }

        var export: WatchWalkHealthExport { WatchWalkHealthExport(health: health) }

        /// The walk's arrival: its import, then its export.
        func arrive() async throws -> ImportedWatchWalk {
            let outcome = await WatchWalkImport.store(walk, in: container, owingHealth: export.isAsked)
            await export.export(walk, after: outcome)
            return try Self.saved(outcome)
        }

        /// What a return to the foreground makes, waited for.
        func retry() async {
            for task in RouteEditWorkout.retryOwed(through: health) {
                await task.value
            }
        }

        /// Whether the hike `hikeID` owes Health a workout, as the store has
        /// it.
        func isOwed(_ hikeID: UUID) -> Bool {
            HikeLocalState.existing(for: hikeID, in: ModelContext(container))?.owedWorkoutFiling != nil
        }

        /// A workout of what the walk was saved as.
        func request(for saved: ImportedWatchWalk) -> HikeWorkoutRequest {
            HikeWorkoutRequest(
                hikeID: saved.hikeID,
                startedAt: walk.startedAt,
                endedAt: walk.endedAt,
                pauses: [],
                distanceMeters: saved.distanceMeters,
                elevationGainMeters: nil,
                elevationLossMeters: nil,
                weather: nil,
                route: saved.route
            )
        }

        static func saved(_ outcome: WatchWalkImportOutcome) throws -> ImportedWatchWalk {
            guard case .imported(let saved) = outcome else { throw NotImported() }
            return saved
        }

        private struct NotImported: Error {}
    }
}
