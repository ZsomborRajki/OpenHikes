//
//  MovementWarningAuthorizationTests+PostOut.swift
//  OpenHikesTests
//
//  What a once-only warning can meet while its banner is with the
//  notification centre. It is counted only once the banner is taken, so
//  whatever arrives before the answer has to leave the banner able to count,
//  and may not send a second one.
//

import Foundation
@testable import OpenHikes
import Testing

extension MovementWarningAuthorizationTests {
    /// A centre that never answers holds everything queued behind the post,
    /// so a fix arriving meanwhile may not add to it.
    @Test(
        "fixes that arrive while a warning is out ask for nothing more",
        arguments: Warning.allCases, [true, false]
    )
    func fixesWhileAWarningIsOut(_ warning: Warning, taken: Bool) async {
        let harness = MovementReminderHarness.harness()
        guard await holdWarning(warning, in: harness) else { return }
        let asked = harness.notifier.authorizationRequests

        for step in 1...5 { observeAgain(warning, in: harness, after: TimeInterval(step) * 10) }
        harness.notifier.answerPost(taken: taken)
        await harness.controller.settle()
        #expect(harness.notifier.authorizationRequests == asked, "no attempt waited behind the post")
        #expect(harness.notifier.postedKinds == (taken ? [warning.kind] : []))

        observeAgain(warning, in: harness, after: 60)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == [warning.kind])
    }

    @Test("a warning that lands after the walk was paused is not said again", arguments: [Warning.offTrail, .dusk])
    func aWarningLandsAfterThePause(_ warning: Warning) async {
        let harness = MovementReminderHarness.harness()
        guard await holdWarning(warning, in: harness) else { return }

        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 0, on: MovementReminderHarness.start)
        harness.notifier.answerPost(taken: true)
        await harness.controller.settle()
        harness.controller.walkDidResumeOrEnd()
        harness.postDidBecomeActive()
        observeAgain(warning, in: harness, after: 60)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [warning.kind])
    }

    /// A pause by hand ends the stop the suggestion was about, so the stop
    /// after it has a suggestion of its own whatever became of this one.
    @Test("a pause suggestion answered by a pause leaves the next stop its own", arguments: [true, false])
    func aPauseSuggestionLandsAfterThePause(taken: Bool) async {
        let harness = MovementReminderHarness.harness()
        guard await holdWarning(.stillness, in: harness) else { return }

        harness.controller.recordingDidPause(at: MovementReminderHarness.anchor, on: MovementReminderHarness.start)
        harness.notifier.answerPost(taken: taken)
        await harness.controller.settle()
        #expect(harness.notifier.withdrawn.last { $0 == .pauseRecording } != nil)
        let first: [MovementReminderKind] = taken ? [.pauseRecording] : []
        #expect(harness.notifier.postedKinds == first)

        harness.controller.recordingDidResume()
        makeEligible(.stillness, in: harness, after: 3600)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == first + [.pauseRecording])
    }

    /// The walk goes on while reminders are off, so its warnings keep their
    /// one allowance: spent if the banner landed, whole if it was refused.
    @Test(
        "turning reminders off while a warning is out keeps the count right",
        arguments: [Warning.offTrail, .dusk], [true, false]
    )
    func theSwitchWhileAWarningIsOut(_ warning: Warning, taken: Bool) async {
        let harness = MovementReminderHarness.harness()
        guard await holdWarning(warning, in: harness) else { return }

        setReminders(on: false, in: harness)
        harness.notifier.answerPost(taken: taken)
        await harness.controller.settle()
        #expect(harness.notifier.withdrawn.contains(warning.kind))

        setReminders(on: true, in: harness)
        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == (taken ? [warning.kind] : []), "nothing is left waiting")

        observeAgain(warning, in: harness, after: 60)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == [warning.kind])
    }

    @Test("an earlier finish while a dusk warning is out keeps the count right", arguments: [true, false])
    func anEarlierFinishWhileADuskWarningIsOut(taken: Bool) async {
        let harness = MovementReminderHarness.harness()
        guard await holdWarning(.dusk, in: harness) else { return }

        clearCondition(.dusk, in: harness)
        harness.notifier.answerPost(taken: taken)
        await harness.controller.settle()
        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == (taken ? [.afterDark] : []))

        makeEligible(.dusk, in: harness, after: 120)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == [.afterDark], "once per walk, and once is owed")
    }

    /// Nothing in the band says the hiker is far enough off to be told, so
    /// it takes a fix past the band to say a warning a pause cancelled.
    @Test("a fix in the band does not bring back a cancelled warning", arguments: [true, false])
    func aBandFixAfterACancel(beforeTheAnswer: Bool) async {
        let harness = MovementReminderHarness.harness()
        guard await holdWarning(.offTrail, in: harness) else { return }

        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 0, on: MovementReminderHarness.start)
        harness.controller.walkDidResumeOrEnd()
        if beforeTheAnswer { observeInBand(in: harness, after: 60) }
        harness.notifier.answerPost(taken: false)
        await harness.controller.settle()
        if !beforeTheAnswer { observeInBand(in: harness, after: 60) }
        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()
        #expect(harness.notifier.posted.isEmpty)

        observeAgain(.offTrail, in: harness, after: 120)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == [.leftTheTrail])
    }

    @Test("a fix in the band does not bring back a warning cancelled at the prompt")
    func aBandFixAfterACancelAtThePrompt() async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.holdsThePrompt = true
        makeEligible(.offTrail, in: harness)
        guard await harness.notifier.awaitPrompt() else { return }

        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 0, on: MovementReminderHarness.start)
        harness.controller.walkDidResumeOrEnd()
        observeInBand(in: harness, after: 60)
        harness.notifier.answerPrompt(allowing: true)
        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()

        #expect(harness.notifier.posted.isEmpty)
    }

    @Test("two warnings due at the same moment are each said once", arguments: [true, false])
    func twoWarningsDueAtOnce(taken: Bool) async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.holdsThePost = true
        makeEligible(.offTrail, in: harness)
        makeEligible(.dusk, in: harness)
        guard await harness.notifier.awaitPost() else { return }
        #expect(harness.notifier.posted.isEmpty, "the second waits for the first's answer")

        harness.notifier.answerPost(taken: taken)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == (taken ? [.leftTheTrail, .afterDark] : [.afterDark]))

        observeAgain(.offTrail, in: harness, after: 60)
        observeAgain(.dusk, in: harness, after: 60)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds.filter { $0 == .leftTheTrail }.count == 1)
        #expect(harness.notifier.postedKinds.filter { $0 == .afterDark }.count == 1)
    }

    // MARK: Helpers

    private func holdWarning(_ warning: Warning, in harness: MovementReminderHarness.Harness) async -> Bool {
        harness.notifier.holdsThePost = true
        makeEligible(warning, in: harness)
        return await harness.notifier.awaitPost()
    }

    private func setReminders(on isOn: Bool, in harness: MovementReminderHarness.Harness) {
        harness.defaults.set(isOn, forKey: SettingsSwitch.movementReminders.key)
        harness.controller.reconcileWithPreferences()
    }

    private func observeInBand(in harness: MovementReminderHarness.Harness, after seconds: TimeInterval) {
        harness.controller.walkObserved(
            offRouteMeters: inBandMeters,
            trailTitle: "Ridge Loop",
            at: MovementReminderHarness.start.addingTimeInterval(MovementReminderPolicy.offTrailDwell + seconds)
        )
    }
}
