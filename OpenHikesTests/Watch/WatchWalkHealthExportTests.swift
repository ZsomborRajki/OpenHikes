//
//  WatchWalkHealthExportTests.swift
//  OpenHikesTests
//
//  Whether a walk from the watch reaches Health, and — as with the phone's own
//  recordings — mostly whether it stays out of it.
//
//  The watch discards the workout it builds, so the phone is the one writer.
//  What is pinned here is that the one writer writes once: on the arrival
//  that saved the walk, for a hiker who asked, and never for an arrival the
//  store refused or one it had already seen.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

@MainActor
@Suite("Walks from the watch reaching Health")
struct WatchWalkHealthExportTests {
    private typealias Fixture = WatchWalkImportTests.Fixture

    @Test("a saved walk is written once, with the track's figures and the watch's climb")
    func aSavedWalkIsWritten() async throws {
        let harness = try Harness(savesToHealth: .on)
        var walk = Fixture.walk()
        walk.elevationGainMeters = 120
        walk.elevationLossMeters = 80

        let outcome = await harness.arrive(walk)

        let request = try #require(harness.writer.written.first)
        #expect(harness.writer.written.count == 1)
        let hike = try #require(try Fixture.hike(request.hikeID, in: harness.container.mainContext))
        guard case .imported(let saved) = outcome else {
            Issue.record("Expected the walk to be imported, got \(outcome)")
            return
        }
        #expect(saved.hikeID == hike.id)
        #expect(saved.route == hike.route)
        #expect(saved.distanceMeters == hike.distanceMeters)
        #expect(request.startedAt == walk.startedAt)
        #expect(request.endedAt == walk.endedAt)
        #expect(request.pauses.isEmpty)
        // The saved hike's figure, which is measured from the track, rather
        // than the watch's own total.
        #expect(request.distanceMeters == hike.distanceMeters)
        #expect(request.route == hike.route)
        #expect(request.elevationGainMeters == 120)
        #expect(request.elevationLossMeters == 80)
    }

    /// Issue #721: the workout used to end at start plus the moving time, an
    /// hour before the hiker stopped. Two legs of 16 s and 8 s, a pause
    /// between them, and a Stop pressed while paused again.
    @Test("a paused walk keeps its real end, with the watch's moving time")
    func aPausedWalkKeepsItsRealEnd() async throws {
        let harness = try Harness(savesToHealth: .on)
        let start = Fixture.start
        let fixes = [0.0, 8, 16, 3616, 3624].enumerated().map { index, offset in
            WatchRecordedFix(
                latitude: Fixture.latitude + Double(index) * 0.0001,
                longitude: Fixture.longitude,
                timestamp: start.addingTimeInterval(offset),
                horizontalAccuracy: 5,
                resumesAfterPause: index == 3
            )
        }
        let walk = WatchRecordedWalk(
            sessionID: UUID(),
            startedAt: start,
            endedAt: start.addingTimeInterval(5000),
            distanceMeters: 44,
            activeSeconds: 24,
            fixes: fixes
        )

        _ = await harness.arrive(walk)

        let request = try #require(harness.writer.written.first)
        #expect(request.startedAt == walk.startedAt)
        #expect(request.endedAt == walk.endedAt)
        #expect(request.pauses == [
            DateInterval(start: start.addingTimeInterval(16), end: start.addingTimeInterval(3616)),
            DateInterval(start: start.addingTimeInterval(3624), end: walk.endedAt),
        ])
        let paused = request.pauses.reduce(0) { $0 + $1.duration }
        #expect(request.endedAt.timeIntervalSince(request.startedAt) - paused == walk.activeSeconds)
    }

    @Test("the hike the walk became is marked as written to Health")
    func theHikeIsMarked() async throws {
        let harness = try Harness(savesToHealth: .on)

        let outcome = await harness.arrive(Fixture.walk())

        guard case .imported(let saved) = outcome else {
            Issue.record("Expected the walk to be imported, got \(outcome)")
            return
        }
        let hikeID = saved.hikeID
        let state = HikeLocalState.existing(for: hikeID, in: harness.container.mainContext)
        #expect(state?.wroteToHealth == true)
    }

    @Test("a hiker who did not ask gets nothing written", arguments: [Harness.Switch.neverSet, .off])
    func nothingIsWrittenWithTheSwitchOff(savesToHealth: Harness.Switch) async throws {
        let harness = try Harness(savesToHealth: savesToHealth)

        let outcome = await harness.arrive(Fixture.walk())

        #expect(outcome.deservesReceipt)
        #expect(harness.writer.written.isEmpty)
    }

    /// Health must never hold a walk this app does not.
    @Test("a walk the store refused is not written")
    func aRefusedImportWritesNothing() async throws {
        let harness = try Harness(savesToHealth: .on)

        let outcome = await harness.arrive(Fixture.walk()) { _ in
            throw Fixture.RefusedSave()
        }

        #expect(outcome == .refused(.notSaved))
        #expect(harness.writer.written.isEmpty)
    }

    /// The case the watch discards its own workout for: one walk, one workout,
    /// however many times the transfer lands.
    @Test("the same walk arriving twice is written once")
    func aRedeliveryIsNotWrittenAgain() async throws {
        let harness = try Harness(savesToHealth: .on)
        let walk = Fixture.walk()

        let first = await harness.arrive(walk)
        let second = await harness.arrive(walk)

        guard case .imported(let saved) = first else {
            Issue.record("Expected the first arrival to be imported, got \(first)")
            return
        }
        let hikeID = saved.hikeID
        #expect(second == .alreadyImported(hikeID))
        #expect(harness.writer.written.count == 1)
    }

    /// The deletion took the workout out of Health too, so writing it again
    /// on the retry would put back a walk the hiker removed (#1115).
    @Test("a walk arriving again after its hike was deleted is not written again")
    func aRedeliveryAfterADeletionIsNotWritten() async throws {
        let harness = try Harness(savesToHealth: .on)
        let walk = Fixture.walk()
        let first = await harness.arrive(walk)
        guard case .imported(let saved) = first else {
            Issue.record("Expected the first arrival to be imported, got \(first)")
            return
        }
        let hikeID = saved.hikeID
        let hike = try #require(try Fixture.hike(hikeID, in: harness.container.mainContext))
        try HikeDeletion.delete([hike])

        let second = await harness.arrive(walk)

        #expect(second == .deleted)
        #expect(harness.writer.written.count == 1)
    }

    /// The mark stays because a failed write can still leave something in
    /// Health, and the mark is what has the hike's deletion ask for it.
    @Test("a failed write keeps the hike, and its mark")
    func aFailedWriteKeepsTheHike() async throws {
        let harness = try Harness(savesToHealth: .on)
        harness.writer.failure = .unavailable

        let outcome = await harness.arrive(Fixture.walk())

        guard case .imported(let saved) = outcome else {
            Issue.record("Expected the walk to be imported, got \(outcome)")
            return
        }
        let hikeID = saved.hikeID
        #expect(harness.writer.written.count == 1)
        #expect(try Fixture.hike(hikeID, in: harness.container.mainContext) != nil)
        let state = HikeLocalState.existing(for: hikeID, in: harness.container.mainContext)
        #expect(state?.wroteToHealth == true)
    }

    // MARK: - Harness

    /// The coordinator's own sequence — store, then export on its outcome —
    /// without the `WCSession` a suite cannot open.
    @MainActor
    struct Harness {
        enum Switch {
            /// A hiker who has never touched it — off, by
            /// ``SettingsSwitch/saveHikesToHealth``.
            case neverSet
            case off
            case on
        }

        let container: ModelContainer
        let writer = StubWorkoutWriter()
        let export: WatchWalkHealthExport

        /// - Parameter container: in memory unless a suite needs the line
        ///   on disk, as the external storage it is in the app.
        init(savesToHealth: Switch, container: ModelContainer? = nil) throws {
            self.container = try container ?? Fixture.modelContainer()
            export = WatchWalkHealthExport(
                writer: writer,
                queue: HikeWorkoutQueue(),
                container: self.container,
                defaults: Self.defaults(savesToHealth: savesToHealth),
                weatherState: { .idle }
            )
        }

        static func defaults(savesToHealth: Switch) -> UserDefaults {
            let defaults = UserDefaults(suiteName: "watch-health-export-\(UUID().uuidString)") ?? .standard
            switch savesToHealth {
            case .neverSet: break
            case .off: defaults.set(false, forKey: SettingsSwitch.saveHikesToHealth.key)
            case .on: defaults.set(true, forKey: SettingsSwitch.saveHikesToHealth.key)
            }
            return defaults
        }

        func arrive(
            _ walk: WatchRecordedWalk,
            save: @Sendable (ModelContext) throws -> Void = { try $0.save() }
        ) async -> WatchWalkImportOutcome {
            let outcome = await WatchWalkImport.store(walk, in: container, owingHealth: export.isAsked, save: save)
            await export.export(walk, after: outcome)
            return outcome
        }
    }
}
