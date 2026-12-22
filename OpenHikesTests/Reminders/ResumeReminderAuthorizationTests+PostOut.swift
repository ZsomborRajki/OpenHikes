//
//  ResumeReminderAuthorizationTests+PostOut.swift
//  OpenHikesTests
//
//  What a Resume reminder can meet while its banner is with the notification
//  centre: fixes, a recording, and the end of the pause it is about.
//

import Foundation
@testable import OpenHikes
import Testing

extension ResumeReminderAuthorizationTests {
    /// The next reminder is measured from the ground the banner told the
    /// hiker about, not from where they were when it landed.
    @Test("fixes while a Resume banner is out do not move what it counted from", arguments: Subject.allCases)
    func fixesWhileAResumeBannerIsOut(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        guard await holdResume(subject, in: harness) else { return }

        observeStep(subject, meters: 2000, after: refusalGap + 60, in: harness)
        harness.notifier.answerPost(taken: true)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == [subject.kind])

        await step(subject, meters: refusalLeg + 50, after: refusalGap * 2, in: harness)
        #expect(harness.notifier.postedKinds == [subject.kind], "no new ground since the banner")

        await step(subject, meters: refusalLeg * 2, after: refusalGap * 2 + 600, in: harness)
        #expect(harness.notifier.postedKinds == [subject.kind, subject.kind])
    }

    /// A phone suspended with the post out hands over its next fix before
    /// the answer. The quiet period is long over, and the ground is new.
    @Test(
        "a reminder earned while another is out follows it, within the cap",
        arguments: Subject.allCases, [true, false]
    )
    func aSecondReminderEarnedWhileOneIsOut(_ subject: Subject, taken: Bool) async {
        let harness = MovementReminderHarness.harness()
        guard await holdResume(subject, in: harness) else { return }

        observeStep(subject, meters: refusalLeg * 2, after: refusalGap * 2, in: harness)
        harness.notifier.answerPost(taken: taken)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds.count == (taken ? 2 : 1))
        let body = harness.notifier.posted.last?.body ?? ""
        #expect(body.contains(MovementReminderWording.distance(refusalLeg * 2)), "\(body)")

        for step in 3...6 {
            await self.step(subject, meters: refusalLeg * Double(step), after: refusalGap * Double(step), in: harness)
        }
        #expect(harness.notifier.postedKinds == allReminders(subject))
    }

    /// The recording kept a fix from the walk while the banner was out, so
    /// what the walk owed may be untrue. The reading after it decides, and a
    /// reading before it does not.
    @Test("a fix a recording kept decides nothing, and the next reading does", arguments: [true, false])
    func aRecordingWhileAWalkBannerIsOut(readsAfterwards: Bool) async {
        let harness = MovementReminderHarness.harness()
        let recording = RecordingState()
        harness.controller.hasActiveRecording = { recording.isActive }
        guard await holdResume(.walk, in: harness) else { return }

        if !readsAfterwards { observeStep(.walk, meters: 1000, after: refusalGap + 30, in: harness) }
        recording.isActive = true
        observeStep(.walk, meters: 0, after: refusalGap + 60, in: harness)
        recording.isActive = false
        if readsAfterwards { observeStep(.walk, meters: 1300, after: refusalGap * 2, in: harness) }
        harness.notifier.answerPost(taken: false)
        await harness.controller.settle()
        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == (readsAfterwards ? [.resumeWalk] : []))
        if readsAfterwards {
            let body = harness.notifier.posted.first?.body ?? ""
            #expect(body.contains(MovementReminderWording.distance(1300)), "\(body)")
        }
    }

    @Test("a Resume banner that lands after its pause ended comes down again", arguments: Subject.allCases)
    func aResumeBannerLandsAfterItsPause(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        guard await holdResume(subject, in: harness) else { return }

        resume(subject, in: harness)
        #expect(!harness.notifier.withdrawn.contains(subject.kind), "the withdrawal waits for the post")
        harness.notifier.answerPost(taken: true)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [subject.kind])
        #expect(harness.notifier.withdrawn.contains(subject.kind))
    }

    @Test("a Resume banner that lands in the next pause costs that pause nothing", arguments: Subject.allCases)
    func aResumeBannerLandsInTheNextPause(_ subject: Subject) async {
        let harness = MovementReminderHarness.harness()
        guard await holdResume(subject, in: harness) else { return }

        resume(subject, in: harness)
        let repausedAfter = refusalGap * 2
        pause(subject, in: harness, after: repausedAfter)
        harness.notifier.answerPost(taken: true)
        await harness.controller.settle()

        for step in 1...4 {
            let seconds = repausedAfter + refusalGap * Double(step)
            await self.step(subject, meters: refusalLeg * Double(step), after: seconds, in: harness)
        }
        #expect(harness.notifier.postedKinds == [subject.kind] + allReminders(subject))
    }

    @Test("two pauses that earn a reminder at the same moment each say it once", arguments: [true, false])
    func twoResumesDueAtOnce(taken: Bool) async {
        let harness = MovementReminderHarness.harness()
        pause(.recording, in: harness)
        pause(.walk, in: harness)
        await harness.controller.settle()
        harness.notifier.holdsThePost = true
        observeStep(.recording, meters: refusalLeg, after: refusalGap, in: harness)
        observeStep(.walk, meters: refusalLeg, after: refusalGap, in: harness)
        guard await harness.notifier.awaitPost() else { return }

        harness.notifier.answerPost(taken: taken)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == (taken ? [.resumeRecording, .resumeWalk] : [.resumeWalk]))

        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds.filter { $0 == .resumeRecording }.count == 1)
        #expect(harness.notifier.postedKinds.filter { $0 == .resumeWalk }.count == 1)
    }

    /// Pauses, earns a reminder and keeps its banner out.
    private func holdResume(_ subject: Subject, in harness: Harness) async -> Bool {
        pause(subject, in: harness)
        await harness.controller.settle()
        harness.notifier.holdsThePost = true
        observeStep(subject, meters: refusalLeg, after: refusalGap, in: harness)
        return await harness.notifier.awaitPost()
    }
}
