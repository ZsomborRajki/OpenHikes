//
//  HikeRecorderTests+ResumeRefusal.swift
//  OpenHikesTests
//
//  A Resume tapped on the Lock Screen that Core Location refuses (#1606).
//
//  The prompt that would grant precise location cannot be shown from the
//  background, so the resume is refused, and the panel is the only place
//  the hiker can be told why. The refusal used to fail the recording in a
//  way that took the panel down before the intent could draw on it. Now the
//  panel stays, paused, and says why; the recording screen still says why
//  too, and dismissing that returns the walk to paused for a Resume that
//  works. A failed recording still never looks like it is running, and the
//  refusal goes with its panel.
//
//  The panel it leaves up still offers Resume and Stop, so both are held
//  here too: a Resume tapped again asks again, and works once the hiker has
//  put it right in Settings, and a Stop asks Stop's question of the paused
//  walk. See ``HikeRecorder/reopenRefusedResume()``.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension HikeRecorderTests {
    private typealias RefusalHarness = (
        controller: HikeLiveActivityController,
        presenter: StubHikeActivityPresenter
    )

    /// Where the refused walk takes its two fixes, and how far apart in
    /// time: a line, so that Stop asks for a name. Named because
    /// `no_magic_numbers` skips a `@Test` body and this is a helper.
    private static let refusedWalkLatitude = 47.63
    private static let refusedWalkSecondLatitude = 47.631
    private static let refusedWalkFixSpacing: TimeInterval = 60

    private func refusalHarness() -> RefusalHarness {
        let presenter = StubHikeActivityPresenter()
        let defaults = Scratch.defaults()
        defaults.set(true, forKey: SettingsSwitch.liveActivities.key)
        return (HikeLiveActivityController(presenter: presenter, defaults: defaults, clock: clock.read), presenter)
    }

    private func coordinator(for recorder: HikeRecorder) -> HikeIntentCoordinator {
        HikeIntentCoordinator(
            recorder: recorder,
            container: container,
            calendar: Calendar(identifier: .gregorian),
            clock: clock.read
        )
    }

    /// A recording with a line and its panel up, paused, and a Lock Screen
    /// Resume refused for precise location `delay` after the pause: by
    /// default past the flip floor the pause started.
    private func refusedLockScreenResume(
        on recorder: HikeRecorder,
        _ harness: RefusalHarness,
        after delay: TimeInterval = HikeLiveActivityController.minimumFlipInterval
    ) async {
        await recorder.start()
        source.deliver(fix(latitude: Self.refusedWalkLatitude))
        clock.advance(by: Self.refusedWalkFixSpacing)
        source.deliver(fix(latitude: Self.refusedWalkSecondLatitude))
        await harness.controller.settle()
        recorder.pause()
        await harness.controller.settle()
        source.hasFullAccuracy = false
        clock.advance(by: delay)
        await coordinator(for: recorder).performHikeActivityControl(.resume)
        await harness.controller.settle()
    }

    @Test("a Lock Screen Resume refused for precise location keeps the paused panel up and says why")
    func refusedResumeIsSaidOnThePanel() async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)

        await refusedLockScreenResume(on: recorder, harness)

        #expect(harness.presenter.endCount == 0, "the panel stays up to say why")
        let shown = harness.presenter.updatedStates.last
        #expect(shown?.controlRefusal == .needsPreciseLocation)
        #expect(shown?.runState == .paused, "a walk that cannot resume is paused, never running")
        #expect(recorder.phase == .failed(.preciseLocationRequired), "and the recording screen says why too")
    }

    /// The Pause before it moved the run-state clock, and the refusal used
    /// to wait on that clock — for good, because nothing publishes to a
    /// failed recording's panel to carry it later.
    @Test("a Resume refused just after the Pause is said on the panel all the same")
    func refusedResumeInsideThePauseFloorIsSaid() async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)

        await refusedLockScreenResume(on: recorder, harness, after: 1)

        #expect(harness.presenter.updatedStates.last?.controlRefusal == .needsPreciseLocation)
        #expect(harness.presenter.updatedStates.last?.runState == .paused)
    }

    /// The panel still offers Resume. A second tap is a second ask, never
    /// ``HikeActivityControlRefusal/notRecording`` over the words that say how
    /// to put it right.
    @Test("tapped again, the panel's Resume asks again and the panel still says why")
    func refusedResumeTappedAgainAsksAgain() async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await refusedLockScreenResume(on: recorder, harness)

        clock.advance(by: HikeLiveActivityController.minimumFlipInterval)
        await coordinator(for: recorder).performHikeActivityControl(.resume)
        await harness.controller.settle()

        #expect(source.fullAccuracyRequests == 2)
        #expect(harness.presenter.endCount == 0)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == .needsPreciseLocation)
        #expect(recorder.phase == .failed(.preciseLocationRequired))
    }

    /// A tap on a panel that has not caught up with the recording yet.
    @Test("a Pause of a paused walk and a Resume of a running one are refused on the panel", arguments: [
        HikeActivityControlAction.pause, .resume,
    ])
    func lateTapIsSaidOnThePanel(_ action: HikeActivityControlAction) async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await recorder.start()
        source.deliver(fix(latitude: Self.refusedWalkLatitude))
        if action == .pause { recorder.pause() }
        await harness.controller.settle()
        let before = recorder.phase

        await coordinator(for: recorder).performHikeActivityControl(action)
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.last?.controlRefusal == .notRecording)
        #expect(recorder.phase == before)
    }

    /// Put right in Settings, and straight back to the Lock Screen: the
    /// panel's own Resume is enough, without opening the app.
    @Test("granted in Settings, the panel's Resume resumes the walk and the refusal goes")
    func refusedResumeIsPutRightFromThePanel() async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await refusedLockScreenResume(on: recorder, harness)

        source.hasFullAccuracy = true
        clock.advance(by: HikeLiveActivityController.minimumFlipInterval)
        await coordinator(for: recorder).performHikeActivityControl(.resume)
        await harness.controller.settle()

        #expect(recorder.phase == .recording)
        #expect(harness.presenter.updatedStates.last?.runState == .running)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == nil)
    }

    /// Put right in the app: the failure dismissed, precision granted, and
    /// Resume. The run state moving is what clears the refusal.
    @Test("put right in the app, the walk resumes and the panel stops saying it could not")
    func refusedResumeIsPutRight() async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await refusedLockScreenResume(on: recorder, harness)

        recorder.dismissFailure()
        #expect(recorder.phase == .paused)
        source.hasFullAccuracy = true
        clock.advance(by: HikeLiveActivityController.minimumFlipInterval)
        await recorder.resume()
        await harness.controller.settle()

        #expect(recorder.phase == .recording)
        #expect(harness.presenter.updatedStates.last?.runState == .running)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == nil)
    }

    /// The panel's Stop opens the app and asks Stop's question, which a
    /// failed recording has no answer to.
    @Test("the panel's Stop asks the walk whose resume was refused for its name")
    func refusedResumeAnswersThePanelsStop() async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await refusedLockScreenResume(on: recorder, harness)
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())

        await question.ask()

        #expect(question.isAskingName)
        #expect(recorder.phase == .paused, "asking ends nothing, and the walk is the paused one it was")
    }

    /// Siri's Stop and the watch's are the same Stop.
    @Test("Siri's Stop saves the walk whose resume was refused")
    func refusedResumeIsStoppedBySiri() async throws {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await refusedLockScreenResume(on: recorder, harness)

        let stopped = try await coordinator(for: recorder).stopRecording()

        guard case .saved = stopped else {
            Issue.record("a walk with a line should be saved, got \(stopped)")
            return
        }
        #expect(recorder.phase == .idle)
    }

    /// The refusal belongs to the walk it was said about: discarded, its
    /// panel goes, and the next walk's panel says nothing about a tap.
    @Test("discarded after the refusal, the panel goes, and the next walk's says nothing of it")
    func refusalGoesWithItsWalk() async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await refusedLockScreenResume(on: recorder, harness)

        await recorder.discard()
        await harness.controller.settle()
        #expect(harness.presenter.endCount == 1)

        source.hasFullAccuracy = true
        await recorder.start()
        source.deliver(fix(latitude: 47.64))
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects.count == 2)
        #expect(harness.presenter.startedStates.last?.controlRefusal == nil)
    }

    /// Once it goes on, a walk whose resume was refused is like any other:
    /// with location gone it stops and says so on every surface, and what was
    /// walked is kept.
    @Test(
        "a walk resumed after a refusal stops and says why when location is taken away again",
        arguments: [RecordingFailure.locationDenied, .preciseLocationRequired]
    )
    func locationTakenAwayAfterARefusedResume(_ loss: RecordingFailure) async throws {
        let harness = refusalHarness()
        let sharedStore = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: sharedStore, liveActivityController: harness.controller)
        await refusedLockScreenResume(on: recorder, harness)
        recorder.dismissFailure()
        source.hasFullAccuracy = true
        await recorder.resume()
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.632))
        await harness.controller.settle()
        #expect(recorder.phase == .recording)
        let stopCount = source.stopCount

        if loss == .locationDenied { source.authorization = .denied } else { source.hasFullAccuracy = false }
        recorder.locationManagerDidChangeAuthorization(CLLocationManager())
        await settleDelegateHop(until: "the lost permission to stop the recording") {
            recorder.phase == .failed(loss)
        }
        await harness.controller.settle()
        await recorder.sharedStateQueue.drain()

        #expect(source.stopCount == stopCount + 1)
        #expect(harness.presenter.endCount == 1, "the Lock Screen stops saying Recording")
        let widgetSnapshot = await sharedStore.savedSnapshots().last
        #expect(widgetSnapshot?.isCapturingFixes == false, "and so does the widget")
        // What the watch's mirror reads, and shows no recording for.
        await #expect(throws: HikeIntentFailure.recording(loss)) {
            _ = try await coordinator(for: recorder).currentRecording()
        }

        recorder.dismissFailure()
        source.authorization = .authorized
        source.hasFullAccuracy = true
        await recorder.resume()
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.633))
        let hike = try await recorder.stop()
        #expect(hike.route.count == 4, "every fix before and after the loss is in the saved hike")
    }

    /// The panel's Resume can be what wakes the app, and what was changed in
    /// Settings before it is then reported while that Resume waits. Its own
    /// answer is the one that counts, and the panel stays up for it.
    @Test("a permission reported while the panel's Resume waits leaves the answer to the Resume", arguments: [
        true, false,
    ])
    func permissionReportedWhileTheResumeWaits(granted: Bool) async {
        let harness = refusalHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await refusedLockScreenResume(on: recorder, harness)
        source.holdsFullAccuracyRequests = true
        clock.advance(by: HikeLiveActivityController.minimumFlipInterval)
        let asked = source.fullAccuracyRequests
        let again = Task { await coordinator(for: recorder).performHikeActivityControl(.resume) }
        await settleDelegateHop(until: "the Resume to ask for precise location") {
            self.source.fullAccuracyRequests == asked + 1
        }

        recorder.locationManagerDidChangeAuthorization(CLLocationManager())
        await settleDelegateHop()
        source.answerFullAccuracyRequests(granted: granted)
        await again.value
        await harness.controller.settle()

        #expect(recorder.phase == (granted ? .recording : .failed(.preciseLocationRequired)))
        #expect(harness.presenter.endCount == 0)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == (granted ? nil : .needsPreciseLocation))
    }
}
