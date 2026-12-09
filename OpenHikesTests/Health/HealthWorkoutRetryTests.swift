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
    /// a second workout beside the first.
    @Test("a write this process never came back from is made again as one workout")
    func anUnfinishedWriteConverges() async throws {
        let store = ScriptedHealthStore()
        let harness = try Harness(store: store)
        let outcome = await WatchWalkImport.store(harness.walk, in: harness.container, owingHealth: true)
        let saved = try Harness.saved(outcome)
        try await harness.writer.write(harness.request(for: saved))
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
        let walk = WatchWalkImportTests.Fixture.walk()

        init(store: ScriptedHealthStore) throws {
            container = try Fixture.modelContainer()
            writer = HealthKitWorkoutWriter(store: store)
            defaults = try #require(UserDefaults(suiteName: "HealthWorkoutRetryTests-\(UUID().uuidString)"))
            defaults.set(true, forKey: SettingsKey.savesHikesToHealth)
        }

        private var export: WatchWalkHealthExport {
            WatchWalkHealthExport(writer: writer, queue: queue, container: container, defaults: defaults) { .idle }
        }

        /// The walk's arrival: its import, then its export.
        func arrive() async throws -> ImportedWatchWalk {
            let outcome = await WatchWalkImport.store(walk, in: container, owingHealth: export.isAsked)
            await export.export(walk, after: outcome)
            return try Self.saved(outcome)
        }

        /// What a return to the foreground makes, waited for.
        func retry() async {
            let health = RouteEditWorkout.Health(
                writer: writer,
                queue: queue,
                container: container,
                defaults: defaults
            ) { .idle }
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
