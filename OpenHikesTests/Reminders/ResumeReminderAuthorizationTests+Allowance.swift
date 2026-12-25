//
//  ResumeReminderAuthorizationTests+Allowance.swift
//  OpenHikesTests
//
//  What a reminder that did not go out costs its pause, which is nothing:
//  ``MovementWatch`` says why.
//
//  Each pause is made while reminders are allowed, and loses permission behind
//  the app's back. A recording paused under a refusal gives its watch back, so
//  it could earn nothing here. A walk keeps its pause through one, which
//  ``walkPausedUnderARefusalCanStillRemind()`` holds.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension ResumeReminderAuthorizationTests {
    /// Just past the quiet period, so every step below is a fresh attempt.
    private var apart: TimeInterval { MovementReminderPolicy.quietFor + 1 }
    /// Past the distance rule, so every step below is new ground as well.
    private var leg: Double { MovementReminderPolicy.awayMeters + 100 }

    @Test("refused attempts leave the pause all its reminders", arguments: Subject.allCases)
    func refusedAttemptsSpendNothing(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false

        await refusedSteps(subject, in: harness)
        #expect(harness.notifier.posted.isEmpty)

        await returnFromSettings(in: harness, allowed: true)
        #expect(harness.notifier.postedKinds == [subject.kind], "the reminder that was owed goes out")

        for step in 4...6 {
            await move(subject, meters: leg * Double(step), after: apart * Double(step), in: harness)
        }
        #expect(
            harness.notifier.postedKinds == Array(repeating: subject.kind, count: 3),
            "the cap counts what could reach the hiker, and it still holds"
        )
    }

    @Test("a walk paused under a refusal can still remind")
    func walkPausedUnderARefusalCanStillRemind() async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.isAuthorized = false
        await settledPause(.walk, in: harness)

        await refusedSteps(.walk, in: harness)
        await returnFromSettings(in: harness, allowed: true)
        await move(.walk, meters: leg * 4, after: apart * 4, in: harness)

        #expect(harness.notifier.postedKinds == [.resumeWalk, .resumeWalk])
    }

    /// Allowed in Settings by a hiker who then locks the phone, so only the
    /// next fix can notice.
    @Test("the next attempt notices a permission the app never came back for", arguments: Subject.allCases)
    func aLaterAttemptPostsWithoutTheForeground(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false
        await refusedSteps(subject, in: harness)

        harness.notifier.isAuthorized = true
        await move(subject, meters: leg * 4, after: apart * 4, in: harness)

        #expect(harness.notifier.postedKinds == [subject.kind])
    }

    @Test("a refusal is asked about once per quiet period, not once per fix", arguments: Subject.allCases)
    func aRefusalIsNotAskedAboutPerFix(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false
        let asked = harness.notifier.authorizationRequests

        await move(subject, meters: leg, after: apart, in: harness)
        for minute in 1...14 {
            let meters = leg + Double(minute) * 50
            await move(subject, meters: meters, after: apart + Double(minute) * 60, in: harness)
        }
        #expect(harness.notifier.authorizationRequests == asked + 1)

        await move(subject, meters: leg * 3, after: apart * 2, in: harness)
        #expect(harness.notifier.authorizationRequests == asked + 2)
    }

    @Test("returning while still refused checks silently and keeps the walk's reminder")
    func aSilentCheckKeepsTheWalkReminder() async {
        let harness = MovementReminderHarness.harness()
        await settledPause(.walk, in: harness)
        harness.notifier.isAuthorized = false
        await move(.walk, meters: leg, after: apart, in: harness)
        let asked = harness.notifier.authorizationRequests

        await returnFromSettings(in: harness, allowed: false)
        #expect(harness.notifier.posted.isEmpty)
        #expect(harness.notifier.silentChecks == 1)
        #expect(harness.notifier.authorizationRequests == asked)

        await returnFromSettings(in: harness, allowed: true)
        #expect(harness.notifier.postedKinds == [.resumeWalk])
    }

    @Test("returning while still refused gives the recording's watch back, reminder and all")
    func aSilentCheckStillEndsTheRecordingWatch() async {
        let harness = MovementReminderHarness.harness()
        var endedWatches = 0
        harness.controller.watchingDidEnd = { endedWatches += 1 }
        await settledPause(.recording, in: harness)
        harness.notifier.isAuthorized = false
        await move(.recording, meters: leg, after: apart, in: harness)
        #expect(endedWatches == 0, "only the foreground check gives it back")

        await returnFromSettings(in: harness, allowed: false)
        #expect(endedWatches == 1)

        await returnFromSettings(in: harness, allowed: true)
        #expect(harness.notifier.posted.isEmpty)
    }

    @Test("a reminder held back by a refusal starts the quiet period when it goes out", arguments: Subject.allCases)
    func aHeldBackReminderStartsTheQuietPeriod(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false
        await move(subject, meters: leg, after: apart, in: harness)

        let returnedAfter = apart * 4
        harness.clock.advance(by: returnedAfter)
        await returnFromSettings(in: harness, allowed: true)
        #expect(harness.notifier.posted.count == 1)

        await move(subject, meters: leg * 2, after: returnedAfter + 60, in: harness)
        #expect(harness.notifier.posted.count == 1, "another crossing, a minute after the banner")

        await move(subject, meters: leg * 3, after: returnedAfter + apart, in: harness)
        #expect(harness.notifier.posted.count == 2)
    }

    @Test("a held-back reminder says how far the hiker has come by now", arguments: Subject.allCases)
    func aHeldBackReminderUsesTheLatestReading(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false
        await move(subject, meters: leg, after: apart, in: harness)
        await move(subject, meters: 2000, after: apart + 60, in: harness)

        await returnFromSettings(in: harness, allowed: true)

        let body = harness.notifier.posted.first?.body ?? ""
        #expect(body.contains(HikeFormat.length(2000)), "\(body)")
    }

    @Test("a held-back recording reminder says how long it has been paused by now")
    func aHeldBackReminderUsesTheCurrentPause() async {
        let harness = MovementReminderHarness.harness()
        await settledPause(.recording, in: harness)
        harness.notifier.isAuthorized = false
        await move(.recording, meters: leg, after: apart, in: harness)

        harness.clock.advance(by: 7200)
        await returnFromSettings(in: harness, allowed: true)

        let body = harness.notifier.posted.first?.body ?? ""
        #expect(body.contains(HikeFormat.duration(7200)), "\(body)")
    }

    @Test("fixes during a slow prompt join the attempt that is waiting", arguments: Subject.allCases)
    func fixesDuringAPromptPostOnce(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.holdsThePrompt = true
        observeStep(subject, meters: leg, after: apart, in: harness)
        guard await harness.notifier.awaitPrompt() else { return }
        observeStep(subject, meters: 2000, after: apart + 60, in: harness)

        harness.notifier.answerPrompt(allowing: true)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [subject.kind])
        let body = harness.notifier.posted.first?.body ?? ""
        #expect(body.contains(HikeFormat.length(2000)), "\(body)")
    }

    @Test("a hiker who came back is owed nothing, and nothing was spent", arguments: Subject.allCases)
    func comingBackDropsTheReminder(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false
        await move(subject, meters: leg, after: apart, in: harness)
        await move(subject, meters: 50, after: apart + 300, in: harness)

        await returnFromSettings(in: harness, allowed: true)
        #expect(harness.notifier.posted.isEmpty)

        await move(subject, meters: leg, after: apart * 2, in: harness)
        #expect(harness.notifier.postedKinds == [subject.kind])
    }

    @Test("a recording holds back the walk's reminder without spending it")
    func aRecordingHoldsBackTheWalkReminder() async {
        let harness = MovementReminderHarness.harness()
        let recording = RecordingState()
        harness.controller.hasActiveRecording = { recording.isActive }
        await settledPause(.walk, in: harness)
        harness.notifier.isAuthorized = false
        await move(.walk, meters: leg, after: apart, in: harness)

        recording.isActive = true
        await returnFromSettings(in: harness, allowed: true)
        #expect(harness.notifier.posted.isEmpty)

        recording.isActive = false
        await returnFromSettings(in: harness, allowed: true)
        #expect(harness.notifier.postedKinds == [.resumeWalk])
    }

    @Test("a fix the recording kept from the walk takes its held-back reminder away")
    func aFixDuringARecordingDropsTheWalkReminder() async {
        let harness = MovementReminderHarness.harness()
        let recording = RecordingState()
        harness.controller.hasActiveRecording = { recording.isActive }
        await settledPause(.walk, in: harness)
        harness.notifier.isAuthorized = false
        await move(.walk, meters: leg, after: apart, in: harness)

        recording.isActive = true
        await move(.walk, meters: 0, after: apart + 600, in: harness)
        recording.isActive = false
        await returnFromSettings(in: harness, allowed: true)
        #expect(harness.notifier.posted.isEmpty, "the hiker is back where they paused")

        await move(.walk, meters: leg, after: apart * 2, in: harness)
        #expect(harness.notifier.postedKinds == [.resumeWalk], "and the walk still has its reminders")
    }

    @Test("a walk reminder silenced after its answer spends none of the walk's allowance")
    func aSilencedAttemptSpendsNothing() async {
        let harness = MovementReminderHarness.harness()
        let recording = RecordingState()
        harness.controller.hasActiveRecording = { recording.isActive }
        await settledPause(.walk, in: harness)
        harness.notifier.holdsThePrompt = true
        observeStep(.walk, meters: leg, after: apart, in: harness)
        guard await harness.notifier.awaitPrompt() else { return }

        recording.isActive = true
        harness.notifier.answerPrompt(allowing: true)
        await harness.controller.settle()
        #expect(harness.notifier.posted.isEmpty)

        recording.isActive = false
        for step in 2...5 {
            await move(.walk, meters: leg * Double(step), after: apart * Double(step), in: harness)
        }
        #expect(harness.notifier.postedKinds == Array(repeating: .resumeWalk, count: 3))
    }

    @Test("an ended pause takes its held-back reminder with it", arguments: Subject.allCases)
    func anEndedPauseOwesNothing(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false
        await move(subject, meters: leg, after: apart, in: harness)

        resume(subject, in: harness)
        await returnFromSettings(in: harness, allowed: true)

        #expect(harness.notifier.posted.isEmpty)
    }

    /// Nor does turning it back on bring the reminder back.
    @Test("the hiker's switch takes a held-back reminder down", arguments: Subject.allCases)
    func theSwitchClearsTheReminder(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false
        await move(subject, meters: leg, after: apart, in: harness)

        harness.defaults.set(false, forKey: SettingsSwitch.movementReminders.key)
        harness.controller.reconcileWithPreferences()
        harness.defaults.set(true, forKey: SettingsSwitch.movementReminders.key)
        await returnFromSettings(in: harness, allowed: true)

        #expect(harness.notifier.posted.isEmpty)
    }

    @Test("returning twice posts a held-back reminder once", arguments: Subject.allCases)
    func returningTwicePostsOnce(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        await settledPause(subject, in: harness)
        harness.notifier.isAuthorized = false
        await move(subject, meters: leg, after: apart, in: harness)

        await returnFromSettings(in: harness, allowed: true)
        await returnFromSettings(in: harness, allowed: true)

        #expect(harness.notifier.postedKinds == [subject.kind])
    }

    /// The other half of
    /// ``MovementReminderControllerTests/foregroundWithNothingWatchedAsksNothing()``.
    @Test("a paused walk with nothing held back asks nothing on the way back")
    func foregroundWithNothingOwedAsksNothing() async {
        let harness = MovementReminderHarness.harness()
        await settledPause(.walk, in: harness)

        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()

        #expect(harness.notifier.silentChecks == 0)
    }

    // MARK: Helpers

    private func settledPause(_ subject: Subject, in harness: Harness) async {
        pause(subject, in: harness)
        await harness.controller.settle()
    }

    /// Each step is new ground past the quiet period, settled so that its
    /// refusal has landed.
    private func refusedSteps(_ subject: Subject, in harness: Harness) async {
        for step in 1...MovementReminderPolicy.maximumReminders {
            await move(subject, meters: leg * Double(step), after: apart * Double(step), in: harness)
        }
    }

    private func returnFromSettings(in harness: Harness, allowed: Bool) async {
        harness.notifier.isAuthorized = allowed
        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()
    }
}
