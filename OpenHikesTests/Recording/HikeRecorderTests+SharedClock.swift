//
//  HikeRecorderTests+SharedClock.swift
//  OpenHikesTests
//
//  The clock a recording hands the widget. The Trail Stats widget ticks it
//  on by itself, so it has to be the figure the recording screen and the
//  Lock Screen show, and not the time since the session began.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

extension HikeRecorderTests {
    /// Reading the stub means awaiting an actor, which a settle condition
    /// cannot do; see `HikeRecorderTests+Sensors.swift`.
    private func firstFixSnapshot(in store: StubRecordingSharedStateStore) async -> SharedRecordingSnapshot? {
        let deadline = ContinuousClock.now + .seconds(5)
        var snapshot = await store.savedSnapshots().last { $0.pointCount == 1 }
        while snapshot == nil, ContinuousClock.now < deadline {
            guard await settlePollTick() else { break }
            snapshot = await store.savedSnapshots().last { $0.pointCount == 1 }
        }
        return snapshot
    }

    @Test("the widget's snapshot carries the recorder's own clock, not the wall clock's")
    func sharedSnapshotCarriesTheRecordersClock() async throws {
        let uptime = TestClock(Date(timeIntervalSince1970: 1000))
        let sharedStore = StubRecordingSharedStateStore()
        let hikeRecorder = HikeRecorder(
            container: container,
            source: source,
            sharedStateStore: sharedStore,
            journalDirectory: directory,
            clock: clock.read,
            uptime: { uptime.now.timeIntervalSince1970 },
            journalFlushDelay: .zero,
            automaticallyRecovers: false
        )
        await hikeRecorder.start()

        // Ninety seconds of recording, of which the wall clock saw thirty:
        // a correction took the other minute back.
        uptime.advance(by: 90)
        clock.advance(by: 30)
        source.deliver(fix(latitude: 47.63))

        let snapshot = try #require(await firstFixSnapshot(in: sharedStore))
        #expect(snapshot.elapsedSeconds == 90)
        #expect(snapshot.recordedSeconds == 90)
        #expect(snapshot.clockStart == snapshot.updatedAt.addingTimeInterval(-90))
        #expect(snapshot.updatedAt.timeIntervalSince(snapshot.startedAt) == 30)
    }
}
