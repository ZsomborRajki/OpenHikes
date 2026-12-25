//
//  HikeRecorderTests+SharedClock.swift
//  OpenHikesTests
//
//  The clock a recording hands the widget and the Lock Screen. Both tick it
//  on by themselves, so it has to be the figure the recording screen shows,
//  and not the time since the session began.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

extension HikeRecorderTests {
    private func makeRecorder(
        countingBy uptime: TestClock,
        sharedStateStore: (any RecordingSharedStateStoring)? = nil,
        liveActivityController: HikeLiveActivityController? = nil
    ) -> HikeRecorder {
        let defaults = Scratch.defaults()
        defaults.set(false, forKey: SettingsSwitch.autoPause.key)
        return HikeRecorder(
            container: container,
            source: source,
            defaults: defaults,
            powerMonitor: PowerStateMonitor(read: { PowerState() }, observesNotifications: false),
            sharedStateStore: sharedStateStore,
            liveActivityController: liveActivityController,
            journalDirectory: directory,
            clock: clock.read,
            uptime: { uptime.now.timeIntervalSince1970 },
            journalFlushDelay: .zero,
            automaticallyRecovers: false
        )
    }

    @Test("the widget's snapshot carries the recorder's own clock, not the wall clock's")
    func sharedSnapshotCarriesTheRecordersClock() async throws {
        let uptime = TestClock(Date(timeIntervalSince1970: 1000))
        let sharedStore = StubRecordingSharedStateStore()
        let hikeRecorder = makeRecorder(countingBy: uptime, sharedStateStore: sharedStore)
        await hikeRecorder.start()

        // Ninety seconds of recording, of which the wall clock saw thirty:
        // a correction took the other minute back.
        uptime.advance(by: 90)
        clock.advance(by: 30)
        source.deliver(fix(latitude: 47.63))

        await settleDelegateHop(until: "the first fix's snapshot to be published") {
            await sharedStore.savedSnapshots().contains { $0.pointCount == 1 }
        }
        let snapshot = try #require(await sharedStore.savedSnapshots().last { $0.pointCount == 1 })
        #expect(snapshot.elapsedSeconds == 90)
        #expect(snapshot.recordedSeconds == 90)
        #expect(snapshot.clockStart == snapshot.updatedAt.addingTimeInterval(-90))
        #expect(snapshot.updatedAt.timeIntervalSince(snapshot.startedAt) == 30)
    }

    /// The wall clock loses a minute here too, and the panel's figure must not.
    @Test("the Lock Screen is handed the same clock while recording, paused and finished")
    func lockScreenCarriesTheRecordersClock() async throws {
        let uptime = TestClock(Date(timeIntervalSince1970: 1000))
        let presenter = StubHikeActivityPresenter()
        let controller = HikeLiveActivityController(
            presenter: presenter,
            defaults: LiveActivityHarness.defaults(),
            clock: clock.read,
            lifecycleCenter: NotificationCenter()
        )
        let hikeRecorder = makeRecorder(countingBy: uptime, liveActivityController: controller)
        await hikeRecorder.start()
        source.deliver(fix(latitude: 47.63))

        uptime.advance(by: 90)
        clock.advance(by: 30)
        source.deliver(fix(latitude: 47.6305))
        await controller.settle()
        let running = try #require(presenter.updatedStates.last)
        #expect(running.runState == .running)
        #expect(running.elapsedSeconds == 90)

        uptime.advance(by: 60)
        clock.advance(by: 60)
        hikeRecorder.pause()
        await controller.settle()
        let paused = try #require(presenter.updatedStates.last)
        #expect(paused.runState == .paused)
        #expect(paused.elapsedSeconds == 150)

        uptime.advance(by: 60)
        clock.advance(by: 60)
        _ = try await hikeRecorder.stop()
        await controller.settle()
        guard case .end(finalState: let finished?, dismissAfter: _) = presenter.calls.last else {
            Issue.record("the stopped recording left no closing figures")
            return
        }
        #expect(finished.runState == .finished)
        #expect(finished.elapsedSeconds == 210)
    }
}
