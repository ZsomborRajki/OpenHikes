//
//  HikeRecorderTests+Energy.swift
//  OpenHikesTests
//
//  That the recorder actually reconfigures the GPS, as opposed to computing a
//  profile and filing it.
//
//  ``RecordingEnergyPolicyTests`` pins what the answer should be; these pin
//  that the answer reaches CoreLocation, at the moments it has to. The failure
//  these exist to catch is silent in the worst way: the policy keeps returning
//  the right profile, the recording screen keeps saying the app is conserving,
//  and the GPS keeps running flat out because nobody pushed the value.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

extension HikeRecorderTests {
    @Test("A session starts at the profile the conditions call for")
    func startAppliesTheCurrentProfile() async throws {
        let hikeRecorder = makeRecorder(powerMonitor: Self.lowPowerMonitor())

        await hikeRecorder.start()

        let applied = try #require(source.currentProfile)
        #expect(applied.desiredAccuracy == RecordingEnergyPolicy.conservingAccuracy)
        #expect(hikeRecorder.energyProfile == applied)
        #expect(
            hikeRecorder.energyNotice != nil,
            "the recording screen has nothing to show the hiker otherwise"
        )
    }

    @Test("A hike begun at full charge stays precise")
    func nominalSessionStaysPrecise() async {
        let hikeRecorder = makeRecorder()

        await hikeRecorder.start()

        #expect(source.currentProfile == .precise)
        #expect(hikeRecorder.energyProfile == .precise)
    }

    /// The transition that has no fix to prompt it. A hiker who stops for
    /// lunch and whose battery drops into Low Power Mode while they eat
    /// produces no location updates at all, so a recorder that only
    /// re-evaluated on an accepted fix would keep the GPS at full accuracy for
    /// exactly as long as the hiker was doing nothing to interrupt it.
    @Test("Low Power Mode arriving mid-hike reconfigures without a fix")
    func powerStateChangeAppliesWithoutAFix() async {
        let reading = Mutex(PowerState())
        let monitor = PowerStateMonitor(
            read: { reading.withLock { $0 } },
            observesNotifications: false
        )
        let hikeRecorder = makeRecorder(powerMonitor: monitor)
        await hikeRecorder.start()
        source.deliver(fix(latitude: 47.63))
        #expect(source.currentProfile == .precise)

        reading.withLock { $0 = PowerState(isLowPowerModeEnabled: true) }
        monitor.refresh()
        // Named rather than best-effort: `observePowerState()` is an
        // `observedValues` loop, so the effect lands a few scheduler hops after
        // `refresh()` — monitor notices, sequence yields, loop resumes,
        // profile is applied. A fixed number of round trips buys an amount of
        // progress that depends on how loaded the machine is, which is the
        // flake `SettleSupport` exists to remove.
        await settleDelegateHop(until: "the conserving profile to be applied") {
            self.source.currentProfile?.desiredAccuracy
                == RecordingEnergyPolicy.conservingAccuracy
        }

        #expect(
            source.currentProfile?.desiredAccuracy
                == RecordingEnergyPolicy.conservingAccuracy
        )
    }

    /// Re-evaluated on every accepted fix, so a walk at steady conditions has
    /// to resolve to one configuration rather than flipping between profiles.
    ///
    /// Nothing to settle for: a fix is applied to the profile inside
    /// ``HikeRecorder/accept(_:receivedAt:)``, which `onMainActor` runs
    /// synchronously while `deliver` is still on the stack.
    @Test("An unchanged profile is not re-applied")
    func unchangedProfileIsNotReapplied() async {
        let hikeRecorder = makeRecorder()
        await hikeRecorder.start()

        for step in 0..<4 {
            clock.advance(by: 10)
            source.deliver(fix(latitude: 47.63 + Double(step) * 0.0004))
        }

        #expect(hikeRecorder.stats.pointCount > 1, "the fixes have to have landed")
        #expect(
            source.appliedProfiles.count == 1,
            "only the initial configuration should have reached CoreLocation"
        )
    }

    /// ``resolvedEnergyProfile()`` only lets `isStationary` through while
    /// fixes are being taken, so a session that is not capturing them resolves
    /// to `.precise` rather than to the wide stationary filter.
    @Test("A stopped session is never described as stationary")
    func inactiveSessionIsNotStationary() {
        let hikeRecorder = makeRecorder()

        #expect(hikeRecorder.isCapturingFixes == false)
        #expect(hikeRecorder.resolvedEnergyProfile() == .precise)
    }

    // MARK: - What the screen says of it

    static func lowPowerMonitor() -> PowerStateMonitor {
        PowerStateMonitor(
            read: { PowerState(isLowPowerModeEnabled: true) },
            observesNotifications: false
        )
    }

    /// With reminders on, the pause's own watch still delivers, and none of it
    /// reaches the track.
    @Test("A pause by hand takes the notice down, and Resume puts it back", arguments: [true, false])
    func aPauseByHandSaysNothingOfTheFeed(remindersEnabled: Bool) async {
        let harness = MovementReminderHarness.harness(remindersEnabled: remindersEnabled)
        let hikeRecorder = makeRecorder(
            movementReminders: harness.controller,
            powerMonitor: Self.lowPowerMonitor()
        )
        await hikeRecorder.start()
        source.deliver(fix(latitude: 47.63))
        #expect(hikeRecorder.energyNotice != nil, "precondition: the recording says it conserves")

        hikeRecorder.pause()
        #expect(hikeRecorder.energyNotice == nil)
        await hikeRecorder.journalQueue.drain()
        #expect(source.movementWatchStarts == (remindersEnabled ? 1 : 0), "precondition: which feed the pause left")
        #expect(hikeRecorder.energyNotice == nil)

        await hikeRecorder.resume()
        #expect(hikeRecorder.phase == .recording)
        #expect(hikeRecorder.energyNotice != nil)
    }

    @Test("A recording that lost its location says nothing of the feed, nor does the pause it goes back to")
    func aFailureSaysNothingOfTheFeed() async {
        let hikeRecorder = makeRecorder(powerMonitor: Self.lowPowerMonitor())
        await hikeRecorder.start()
        source.deliver(fix(latitude: 47.63))

        source.authorization = .denied
        hikeRecorder.locationManagerDidChangeAuthorization(CLLocationManager())
        await settleDelegateHop(until: "the lost permission to fail the recording") {
            hikeRecorder.phase == .failed(.locationDenied)
        }
        #expect(hikeRecorder.energyNotice == nil)

        hikeRecorder.dismissFailure()
        #expect(hikeRecorder.phase == .paused)
        #expect(hikeRecorder.energyNotice == nil)
    }

    @Test("A recording being saved says nothing of the feed")
    func aSaveSaysNothingOfTheFeed() async throws {
        let sharedStore = BlockingClearRecordingSharedStateStore()
        let hikeRecorder = makeRecorder(
            sharedStateStore: sharedStore,
            powerMonitor: Self.lowPowerMonitor()
        )
        await hikeRecorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 10)
        source.deliver(fix(latitude: 47.6302))

        // The id rather than the hike: a model does not cross out of a task.
        let stop = Task { try await hikeRecorder.stop().id }
        await sharedStore.waitForClearToStart()
        #expect(hikeRecorder.phase == .saving)
        #expect(hikeRecorder.energyNotice == nil)

        await sharedStore.releaseClear()
        _ = try await stop.value
    }

    @Test("A Start still waiting for its permission says nothing of a feed, the last recording's or its own")
    func aWaitingStartSaysNothingOfAFeed() async {
        let reading = Mutex(PowerState(isLowPowerModeEnabled: true))
        let monitor = PowerStateMonitor(
            read: { reading.withLock { $0 } },
            observesNotifications: false
        )
        let hikeRecorder = makeRecorder(powerMonitor: monitor)
        await hikeRecorder.start()
        #expect(hikeRecorder.energyNotice != nil, "precondition: the last recording had something to say")
        await hikeRecorder.discard()

        source.authorization = .notDetermined
        await hikeRecorder.start()

        #expect(hikeRecorder.phase == .waitingForFix)
        #expect(hikeRecorder.energyNotice == nil)

        let hot = PowerState(isLowPowerModeEnabled: true, thermalState: .serious)
        reading.withLock { $0 = hot }
        monitor.refresh()
        let hotReason = RecordingEnergyPolicy.profile(
            for: .init(isLowPowerModeEnabled: true, thermalState: .serious)
        ).reason
        await settleDelegateHop(until: "the heat to reach the recorder") {
            hikeRecorder.energyProfile.reason == hotReason
        }
        #expect(hikeRecorder.energyNotice == nil, "nothing records yet, so nothing records at ten meters")
    }
}
