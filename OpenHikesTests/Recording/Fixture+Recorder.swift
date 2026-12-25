//
//  Fixture+Recorder.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import SwiftData

private enum ShortWalk {
    static let start = 47.63
    static let end = 47.632
    static let longitude = 12.86
    static let altitude = 600.0
}

extension Fixture {
    /// Has nothing of the app's or the machine's. `uptime` follows `clock` unless a test moves the two apart.
    static func recorder(
        in container: ModelContainer,
        saveModelContext: @escaping (ModelContext) throws -> Void = { try $0.save() },
        source: any RecordingLocationSource = StubRecordingLocationSource(),
        clock: TestClock = TestClock(),
        uptime: TestClock? = nil,
        journal: URL = Scratch.path(),
        defaults: UserDefaults = Scratch.defaults(),
        sharedStateStore: (any RecordingSharedStateStoring)? = nil,
        automaticallyRecovers: Bool = false
    ) -> HikeRecorder {
        let uptimeClock = uptime ?? clock
        return HikeRecorder(
            container: container,
            saveModelContext: saveModelContext,
            photoStore: PhotoStoreSandbox().store,
            source: source,
            defaults: defaults,
            powerMonitor: .steady,
            sharedStateStore: sharedStateStore,
            journalDirectory: journal,
            clock: clock.read,
            uptime: { uptimeClock.now.timeIntervalSince1970 },
            automaticallyRecovers: automaticallyRecovers
        )
    }

    static func fix(latitude: Double, at time: Date) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: ShortWalk.longitude),
            altitude: ShortWalk.altitude,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: time
        )
    }
}

extension StubRecordingLocationSource {
    /// A minute and 200-odd meters, which the distance accumulator does not take for standing still.
    func walk(_ clock: TestClock) {
        deliver(Fixture.fix(latitude: ShortWalk.start, at: clock.now))
        clock.advance(by: 60)
        deliver(Fixture.fix(latitude: ShortWalk.end, at: clock.now))
    }
}

extension PowerStateMonitor {
    /// A cool device out of Low Power Mode, whatever the machine is.
    static var steady: PowerStateMonitor {
        PowerStateMonitor(read: { PowerState() }, observesNotifications: false)
    }
}
