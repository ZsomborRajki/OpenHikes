//
//  HikeRecorderTests+Reminders.swift
//  OpenHikesTests
//
//  ``MovementReminderControllerTests`` pins what the controller decides. These
//  pin that the recorder asks it, and that the GPS does what the answer says: a
//  pause that stopped the feed anyway would bring no fix to remind on.
//
//  And that Stop and Resume tell the controller the pause is over before they
//  wait on anything. A permission answer that landed in those waits would
//  otherwise post a Resume reminder, and the withdrawal behind it would take
//  that straight back down.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

extension HikeRecorderTests {
    /// Where the recording starts, and a point six hundred metres north of it:
    /// past ``MovementReminderPolicy/awayMeters``, and no jump to the recorder.
    private static let trailheadLatitude = 47.63
    private static let downTheValleyLatitude = 47.6354
    /// A second track point twenty metres up the path, so a Stop has a route to
    /// save.
    private static let upThePathLatitude = 47.6302
    private static let upThePathAfter: TimeInterval = 10
    private static let pausedFor: TimeInterval = 1800

    /// A recorder recording, with a reminder controller behind it.
    private func recordingRecorder(
        _ harness: MovementReminderHarness.Harness
    ) async -> HikeRecorder {
        let hikeRecorder = makeRecorder(movementReminders: harness.controller)
        await hikeRecorder.start()
        source.deliver(fix(latitude: Self.trailheadLatitude))
        return hikeRecorder
    }

    @Test("a pause keeps a watch alive rather than stopping the feed")
    func pauseWatchesForMovement() async {
        let harness = MovementReminderHarness.harness()
        let hikeRecorder = await recordingRecorder(harness)
        let stopsBefore = source.stopCount

        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()

        #expect(source.movementWatchStarts == 1)
        #expect(
            source.stopCount == stopsBefore,
            "the feed is swapped, not torn down — see startMovementWatch()"
        )
    }

    @Test("a pause with reminders off stops everything, as it always did")
    func pauseWithoutRemindersStopsTheFeed() async {
        let harness = MovementReminderHarness.harness(remindersEnabled: false)
        let hikeRecorder = await recordingRecorder(harness)

        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()

        #expect(source.movementWatchStarts == 0)
        #expect(source.stopCount == 1)
    }

    @Test("a fix that arrives while paused can post the resume reminder")
    func aPausedRecorderRemindsOnMovement() async {
        let harness = MovementReminderHarness.harness()
        let hikeRecorder = await recordingRecorder(harness)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()

        clock.advance(by: 1800)
        source.deliver(fix(latitude: Self.downTheValleyLatitude, accuracy: 30))
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [.resumeRecording])
        #expect(
            hikeRecorder.stats.pointCount == 1,
            "a watch fix is evidence the hiker moved, never part of the track"
        )
    }

    /// Nothing in the new process holds the anchor the last one had.
    @Test("a pause recovered from the journal is watched again")
    func recoveredPauseIsRearmed() async throws {
        let harness = MovementReminderHarness.harness()
        try await leaveJournal(.paused, fixes: [(Self.trailheadLatitude, 12.86)])
        let hikeRecorder = makeRecorder(movementReminders: harness.controller)

        await hikeRecorder.recoverOpenSession()
        clock.advance(by: 1800)
        source.deliver(fix(latitude: Self.downTheValleyLatitude, accuracy: 30))
        await harness.controller.settle()

        #expect(hikeRecorder.phase == .paused)
        #expect(source.movementWatchStarts == 1)
        #expect(harness.notifier.postedKinds == [.resumeRecording])
    }

    /// With When In Use authorization the feed holds a background activity
    /// session and the location indicator for the rest of the pause, so
    /// stopping the reminders alone is not enough.
    @Test("turning reminders off mid-pause stops the feed the pause started")
    func disablingRemindersMidPauseStopsTheFeed() async {
        let harness = MovementReminderHarness.harness()
        let hikeRecorder = await recordingRecorder(harness)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        #expect(source.movementWatchStarts == 1, "precondition: the pause is being watched")
        let stopsBefore = source.stopCount

        harness.defaults.set(false, forKey: SettingsSwitch.movementReminders.key)
        await harness.controller.settle()

        #expect(
            source.stopCount == stopsBefore + 1,
            "the coarse feed a pause started has to go with the switch"
        )
    }

    @Test("a pause the hiker cannot be notified about stops the feed")
    func pauseWithNotificationsDeniedStopsTheFeed() async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.isAuthorized = false
        let hikeRecorder = await recordingRecorder(harness)

        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        await harness.controller.settle()

        #expect(
            source.stopCount == 1,
            "a refusal costs the hiker what the switch costs them: nothing"
        )
    }

    /// The refusal comes while the pause is still being written, so what the
    /// pause was told is stale by the time the sensors are parked.
    ///
    /// The queue is held for that order. `pause()` starts the notification work
    /// and the journal work on two queues that do not wait for each other, and
    /// with the write landing first the recorder starts a watch and then stops
    /// it, which is right too but another branch.
    @Test("a refusal answered during the journal write never starts the feed")
    func refusalDuringTheJournalWriteNeverStartsTheWatch() async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.isAuthorized = false
        let hikeRecorder = await recordingRecorder(harness)
        let write = TestGate()
        hikeRecorder.journalQueue.enqueue { await write.wait() }

        hikeRecorder.pause()
        await harness.controller.settle()
        write.open()
        await hikeRecorder.journalQueue.drain()

        #expect(source.movementWatchStarts == 0)
        #expect(source.stopCount == 1)
    }

    /// The recording is running again by the time the prompt is refused, and
    /// parking its sensors would stop it.
    @Test("a refusal that lands after Resume leaves the recording running")
    func lateRefusalDoesNotParkAResumedRecording() async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.holdsThePrompt = true
        let hikeRecorder = await recordingRecorder(harness)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        guard await harness.notifier.awaitPrompt() else { return }
        await hikeRecorder.resume()
        let stopsBefore = source.stopCount

        harness.notifier.answerPrompt(allowing: false)
        await harness.controller.settle()

        #expect(hikeRecorder.phase != .paused, "precondition: the hiker resumed")
        #expect(
            source.stopCount == stopsBefore,
            "a late answer is about the pause that asked, and that pause is over"
        )
    }

    /// The same race with the switch. The controller tells the recorder before
    /// there is anything parked, so the parking, coming later, has to ask.
    @Test("a switch flipped during the journal write never starts the feed")
    func switchDuringTheJournalWriteNeverStartsTheWatch() async {
        let harness = MovementReminderHarness.harness()
        let hikeRecorder = await recordingRecorder(harness)
        let write = TestGate()
        hikeRecorder.journalQueue.enqueue { await write.wait() }

        hikeRecorder.pause()
        harness.defaults.set(false, forKey: SettingsSwitch.movementReminders.key)
        harness.controller.reconcileWithPreferences()
        write.open()
        await hikeRecorder.journalQueue.drain()
        await harness.controller.settle()

        #expect(source.movementWatchStarts == 0)
        #expect(
            harness.controller.isWatchingPausedRecording == false,
            "the switch took the watch with it; the parking may not hand it back"
        )
        #expect(
            source.stopCount == 1,
            "the pause ends up as expensive as one taken with the switch already off"
        )
    }

    @Test("resuming stops the watch and takes the reminder down")
    func resumingStopsTheWatch() async {
        let harness = MovementReminderHarness.harness()
        let hikeRecorder = await recordingRecorder(harness)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()

        await hikeRecorder.resume()
        await harness.controller.settle()

        #expect(source.movementWatchStops >= 1)
        #expect(harness.notifier.withdrawn.contains(.resumeRecording))
    }

    /// Stop waits on the widget's fixes and the journal before it releases the
    /// sensors, and the answer lands in those waits.
    @Test("a permission answer landing while Stop waits posts nothing")
    func aPermissionAnswerDuringStopPostsNothing() async throws {
        let harness = MovementReminderHarness.harness()
        guard let hikeRecorder = await recorderHoldingAReminder(harness) else { return }
        let write = TestGate()
        hikeRecorder.journalQueue.enqueue { await write.wait() }

        let stopping = Task { try await hikeRecorder.stop().id }
        await settleDelegateHop(until: "Stop to start saving") { hikeRecorder.phase == .saving }
        harness.notifier.answerPrompt(allowing: true)
        await harness.controller.settle()
        write.open()
        _ = try await stopping.value

        #expect(harness.notifier.posted.isEmpty, "the recording was over before the answer came")
        #expect(harness.notifier.withdrawn.contains(.resumeRecording))
    }

    /// Resume is held in the precision sheet it can put up before it reopens
    /// the journal.
    @Test("a permission answer landing while Resume waits posts nothing")
    func aPermissionAnswerDuringResumePostsNothing() async {
        let harness = MovementReminderHarness.harness()
        guard let hikeRecorder = await recorderHoldingAReminder(harness) else { return }
        source.hasFullAccuracy = false
        source.holdsFullAccuracyRequests = true

        let resuming = Task { await hikeRecorder.resume() }
        await settleDelegateHop(until: "Resume to ask for precise location") {
            self.source.fullAccuracyRequests == 1
        }
        harness.notifier.answerPrompt(allowing: true)
        await harness.controller.settle()
        source.answerFullAccuracyRequests(granted: true)
        await resuming.value

        #expect(hikeRecorder.phase == .recording, "precondition: the hiker resumed")
        #expect(harness.notifier.posted.isEmpty, "the recording was running again before the answer came")
    }

    /// A recorder paused two points into its track, with a Resume reminder
    /// earned and its permission prompt left on screen. `nil` when the prompt
    /// never came, which is already a failure.
    private func recorderHoldingAReminder(
        _ harness: MovementReminderHarness.Harness
    ) async -> HikeRecorder? {
        let hikeRecorder = await recordingRecorder(harness)
        clock.advance(by: Self.upThePathAfter)
        source.deliver(fix(latitude: Self.upThePathLatitude))
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        await harness.controller.settle()
        harness.notifier.holdsThePrompt = true
        clock.advance(by: Self.pausedFor)
        source.deliver(fix(latitude: Self.downTheValleyLatitude, accuracy: 30))
        guard await harness.notifier.awaitPrompt() else { return nil }
        return hikeRecorder
    }
}
