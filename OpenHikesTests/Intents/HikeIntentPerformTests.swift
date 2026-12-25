//
//  HikeIntentPerformTests.swift
//  OpenHikesTests
//
//  The `AppIntent`s themselves, performed: that one resolves a coordinator,
//  reaches the recorder, and hands a refusal back as the refusal.
//
//  What the hiker *hears* is asserted where it is built, in
//  `HikeIntentPhrasingTests`: `perform()` returns an opaque `some IntentResult
//  & ProvidesDialog`, whose dialog a caller cannot read back.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

@Suite("Hike intents")
final class HikeIntentPerformTests {
    private let container: ModelContainer
    private let source = StubRecordingLocationSource()
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(
            "intent-perform-\(UUID().uuidString)",
            isDirectory: true
        )
    private var recorder: HikeRecorder?

    init() throws {
        container = try Fixture.modelContainer()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test("the start intent starts the recorder it was given")
    func startIntentReachesTheRecorder() async throws {
        try await withCoordinator {
            _ = try await StartHikeRecordingIntent().perform()
        }

        #expect(source.startCount == 1)
    }

    @Test("the stop intent refuses when nothing is being recorded")
    func stopIntentRefusesWithoutARecording() async throws {
        try await withCoordinator {
            await #expect(throws: HikeIntentFailure.noActiveRecording) {
                _ = try await StopHikeRecordingIntent().perform()
            }
        }
    }

    @Test("the progress intent refuses when nothing is being recorded")
    func progressIntentRefusesWithoutARecording() async throws {
        try await withCoordinator {
            await #expect(throws: HikeIntentFailure.noActiveRecording) {
                _ = try await CurrentHikeProgressIntent().perform()
            }
        }
    }

    @Test("the last-hike intent says the store is empty rather than failing oddly")
    func lastHikeIntentReportsAnEmptyStore() async throws {
        try await withCoordinator {
            await #expect(throws: HikeIntentFailure.noHikesYet) {
                _ = try await LastHikeIntent().perform()
            }
        }
    }

    @Test("the hike-summary intent says its hike is gone, not that the library is empty")
    func hikeSummaryIntentReportsADeletedHike() async throws {
        let context = ModelContext(container)
        let deleted = Hike(title: "Deleted since", distanceMeters: 4000)
        context.insert(deleted)
        context.insert(Hike(title: "Still here", distanceMeters: 8000))
        try context.save()
        let intent = HikeDurationIntent()
        intent.hike = HikeEntity(HikeIntentCoordinator.report(for: deleted))
        context.delete(deleted)
        try context.save()

        try await withCoordinator {
            await #expect(throws: HikeIntentFailure.hikeNotFound) {
                _ = try await intent.perform()
            }
        }
    }

    /// The hand-off to the foreground fails outside a real intent execution, so
    /// what is pinned is that the authorization is read before the recorder is
    /// touched.
    @Test("starting before location has ever been asked defers to the foreground")
    func startIntentDefersWhenPermissionWasNeverAsked() async throws {
        source.authorization = .notDetermined

        try await withCoordinator {
            await #expect(throws: (any Error).self) {
                _ = try await StartHikeRecordingIntent().perform()
            }
        }

        #expect(source.startCount == 0)
        #expect(recorder?.phase == .idle)
    }

    @Test("starting at reduced accuracy defers to the foreground too")
    func startIntentDefersWhenAccuracyIsReduced() async throws {
        source.hasFullAccuracy = false

        try await withCoordinator {
            await #expect(throws: (any Error).self) {
                _ = try await StartHikeRecordingIntent().perform()
            }
        }

        #expect(source.startCount == 0)
        #expect(recorder?.phase == .idle)
    }

    // MARK: - Harness

    /// Runs `body` with the intents resolving to a coordinator over this
    /// suite's own recorder and store. Nothing is registered with
    /// `AppDependencyManager` here, so an intent that asked it for one would
    /// trap.
    private func withCoordinator(
        _ body: () async throws -> Void
    ) async throws {
        let instance = HikeRecorder(
            container: container,
            source: source,
            defaults: Scratch.defaults(),
            powerMonitor: PowerStateMonitor(
                read: { PowerState() },
                observesNotifications: false
            ),
            journalDirectory: directory,
            journalFlushDelay: .zero,
            automaticallyRecovers: false
        )
        recorder = instance
        let coordinator = HikeIntentCoordinator(
            recorder: instance,
            container: container
        )
        try await HikeIntentContext.$override.withValue(coordinator) {
            try await body()
        }
    }
}
