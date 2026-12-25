//
//  HikeRecorderTests+Sleep.swift
//  OpenHikesTests
//
//  A recording's clock on a phone that sleeps, as one may all through a pause.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import RealModule
import Testing

extension HikeRecorderTests {
    /// The system's clock that "advances during sleep" (`mach_time.h`).
    private static func secondsWithSleep() -> TimeInterval {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let nanoseconds = mach_continuous_time() * UInt64(timebase.numer) / UInt64(timebase.denom)
        return TimeInterval(nanoseconds) / TimeInterval(NSEC_PER_SEC)
    }

    /// Holds nothing on a machine that has not slept since it started, where
    /// the clock that leaves sleep out reads the same.
    @Test("the app's recordings count by a clock that goes on while the phone sleeps")
    func theAppsClockCountsSleep() {
        let uptime = makeRecorder().uptime
        let before = Self.secondsWithSleep()
        let reading = uptime()
        let after = Self.secondsWithSleep()

        #expect(before <= reading)
        #expect(reading <= after)
    }

    /// A recorder on a phone whose one clock is moved by the test, asleep or
    /// not.
    private func makeRecorderCountingSleep(
        sharedStateStore: (any RecordingSharedStateStoring)? = nil
    ) -> HikeRecorder {
        let defaults = Scratch.defaults()
        defaults.set(false, forKey: SettingsSwitch.autoPause.key)
        return HikeRecorder(
            container: container,
            source: source,
            defaults: defaults,
            powerMonitor: PowerStateMonitor(read: { PowerState() }, observesNotifications: false),
            sharedStateStore: sharedStateStore,
            journalDirectory: directory,
            clock: clock.read,
            uptime: { [clock] in clock.now.timeIntervalSince1970 },
            journalFlushDelay: .zero,
            automaticallyRecovers: false
        )
    }

    @Test("a pause slept through is in the recording's clock, and is no walking")
    func aPauseSleptThroughIsCounted() async throws {
        let hikeRecorder = makeRecorderCountingSleep()
        await hikeRecorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.6305))
        let pace = try #require(hikeRecorder.stats.averageSpeedMetersPerSecond)

        hikeRecorder.pause()
        clock.advance(by: 3600)
        #expect(hikeRecorder.elapsedSeconds() == 3660)
        await hikeRecorder.resume()
        #expect(hikeRecorder.elapsedSeconds() == 3660)

        source.deliver(fix(latitude: 47.6305))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        #expect(hikeRecorder.elapsedSeconds() == 3720)
        #expect(hikeRecorder.stats.pointCount == 4)
        let average = try #require(hikeRecorder.stats.averageSpeedMetersPerSecond)
        #expect(average.isApproximatelyEqual(to: pace, absoluteTolerance: 0.01))
    }

    @Test("time slept through while recording is in the clock the widget is handed")
    func aSleepWhileRecordingIsCounted() async throws {
        let sharedStore = StubRecordingSharedStateStore()
        let hikeRecorder = makeRecorderCountingSleep(sharedStateStore: sharedStore)
        await hikeRecorder.start()
        source.deliver(fix(latitude: 47.63))

        clock.advance(by: 3600)
        #expect(hikeRecorder.elapsedSeconds() == 3600)

        source.deliver(fix(latitude: 47.6305))
        await settleDelegateHop(until: "the snapshot after the sleep to be published") {
            await sharedStore.savedSnapshots().contains { $0.pointCount == 2 }
        }
        let snapshot = try #require(await sharedStore.savedSnapshots().last { $0.pointCount == 2 })
        #expect(snapshot.elapsedSeconds == 3600)
        #expect(snapshot.clockStart == snapshot.startedAt)
    }
}
