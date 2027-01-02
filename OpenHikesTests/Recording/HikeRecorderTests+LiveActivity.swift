//
//  HikeRecorderTests+LiveActivity.swift
//  OpenHikesTests
//
//  That a recording reaches the Lock Screen, with the figures the widget gets,
//  and that every way it can end takes it off again: a panel left up reports a
//  walk that is over. The policy is `HikeLiveActivityControllerTests`'.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import SwiftData
import Testing
import UIKit

extension HikeRecorderTests {
    private static let firstFixLatitude = 47.63
    private static let secondFixLatitude = 47.6302

    private func liveActivityHarness(lifecycleCenter: NotificationCenter = .default) -> (
        controller: HikeLiveActivityController,
        presenter: StubHikeActivityPresenter
    ) {
        let presenter = StubHikeActivityPresenter()
        let defaults = Scratch.defaults()
        defaults.set(true, forKey: SettingsSwitch.liveActivities.key)
        return (
            HikeLiveActivityController(
                presenter: presenter,
                defaults: defaults,
                clock: clock.read,
                lifecycleCenter: lifecycleCenter
            ),
            presenter
        )
    }

    @Test("the first accepted fix puts the recording on the Lock Screen")
    func recordingStartsAnActivity() async throws {
        let harness = liveActivityHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        await harness.controller.settle()

        let sessionID = try #require(recorder.sessionID)
        #expect(
            harness.presenter.startedSubjects == [.recording(sessionID: sessionID)]
        )
    }

    /// Read off an update, because the activity starts with the recording,
    /// before there is a fix to report.
    @Test("the activity carries the recorder's own figures")
    func activityCarriesRecorderFigures() async throws {
        let harness = liveActivityHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        await harness.controller.settle()
        #expect(harness.presenter.startedStates.count == 1)

        clock.advance(by: HikeLiveActivityController.minimumUpdateInterval)
        source.deliver(fix(latitude: 47.6305))
        await harness.controller.settle()

        let latest = try #require(harness.presenter.updatedStates.last)
        #expect(latest.distanceMeters == recorder.stats.distanceMeters)
        #expect(latest.pointCount == recorder.stats.pointCount)
        #expect(latest.runState == .running)
        #expect(recorder.stats.pointCount == 2)
    }

    @Test("pausing updates the activity rather than ending it")
    func pausingKeepsTheActivity() async {
        let harness = liveActivityHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        await harness.controller.settle()

        recorder.pause()
        await harness.controller.settle()
        #expect(harness.presenter.endCount == 0)
        #expect(harness.presenter.updatedStates.last?.runState == .paused)
    }

    @Test("discarding a recording removes the activity at once")
    func discardingRemovesTheActivity() async {
        let harness = liveActivityHarness()
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        await harness.controller.settle()

        await recorder.discard()
        await harness.controller.settle()
        #expect(harness.controller.activeSubject == nil)
        #expect(
            harness.presenter.calls.last == .end(finalState: nil, dismissAfter: nil)
        )
    }

    /// A recording started and stopped on a locked phone, where the system
    /// refuses the panel, so there is none to end.
    @Test("a refused recording that has ended is not offered again", arguments: [true, false])
    func endedRefusedRecordingIsNotOffered(saving: Bool) async throws {
        let center = NotificationCenter()
        let harness = liveActivityHarness(lifecycleCenter: center)
        harness.presenter.refusesStarts = .max
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 10)
        source.deliver(fix(latitude: 47.6302))
        await harness.controller.settle()
        #expect(harness.presenter.startedSubjects.count == 1)
        #expect(harness.controller.activeSubject == nil, "precondition: the system refused it")

        if saving {
            _ = try await recorder.stop()
        } else {
            await recorder.discard()
        }
        await harness.controller.settle()
        let startsAtTheEnd = harness.presenter.startedSubjects.count
        harness.presenter.refusesStarts = 0
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects.count == startsAtTheEnd)
        #expect(harness.controller.activeSubject == nil)
    }

    /// A recorder with its activity on screen, whose Stop could not save. The
    /// second save fails, because the first is the draft's
    /// (`ensureRecordingHike`).
    private func recorderAfterAFailedStop(
        controller: HikeLiveActivityController
    ) async throws -> HikeRecorder {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(
            liveActivityController: controller,
            saveModelContext: saver.save
        )
        await recorder.start()
        source.deliver(fix(latitude: Self.firstFixLatitude))
        clock.advance(by: 10)
        source.deliver(fix(latitude: Self.secondFixLatitude))
        await controller.settle()
        let sessionID = try #require(recorder.sessionID)
        #expect(
            controller.activeSubject == .recording(sessionID: sessionID),
            "the recording has to reach the Lock Screen before losing it can be asserted"
        )

        do {
            _ = try await recorder.stop()
            Issue.record("the injected persistence failure was ignored")
        } catch let failure as RecordingFailure {
            guard case .save = failure else {
                Issue.record("the stop returned the wrong failure")
                throw failure
            }
        }
        await controller.settle()
        guard case .failed = recorder.phase else {
            Issue.record("the injected failure did not leave the recorder failed")
            throw RecordingFailure.save
        }
        return recorder
    }

    /// Removed at once, and not left with the walk's totals: see
    /// ``HikeRecorder/fail(_:endLocationUpdates:endsActivity:)``.
    @Test("a failed save takes the recording off the Lock Screen")
    func failedSaveEndsTheActivity() async throws {
        let harness = liveActivityHarness()
        let recorder = try await recorderAfterAFailedStop(
            controller: harness.controller
        )

        #expect(harness.controller.activeSubject == nil)
        #expect(
            harness.presenter.calls.last == .end(finalState: nil, dismissAfter: nil)
        )
        #expect(recorder.canRetrySave, "the save is still retryable; the panel was never the retry")
    }

    /// A failed recorder is still `isActive`, so a scene change publishes one
    /// more snapshot, for the widget. Handed to the controller too, it would
    /// start a second activity.
    @Test("a scene change after a failed save starts no replacement activity")
    func sceneChangeAfterAFailedSaveStartsNoSecondActivity() async throws {
        let harness = liveActivityHarness()
        let recorder = try await recorderAfterAFailedStop(
            controller: harness.controller
        )

        recorder.sceneWillResignActive()
        recorder.sceneDidBecomeActive()
        await recorder.journalQueue.drain()
        await harness.controller.settle()

        #expect(harness.controller.activeSubject == nil)
        #expect(
            harness.presenter.startedSubjects.count == 1,
            "the one this recording began with, and no replacement for it"
        )
    }

    enum Ending: CaseIterable {
        case stop, discard
    }

    /// The session is still there while the widget's copy is taken down, and
    /// nothing would end a panel put up in that wait.
    @Test("a scene change while a recording is put away starts no replacement activity", arguments: Ending.allCases)
    func sceneChangeAsARecordingEndsStartsNoSecondActivity(_ ending: Ending) async throws {
        let harness = liveActivityHarness()
        let sharedStore = BlockingClearRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: sharedStore, liveActivityController: harness.controller)
        await recorder.start()
        source.deliver(fix(latitude: Self.firstFixLatitude))
        clock.advance(by: 10)
        source.deliver(fix(latitude: Self.secondFixLatitude))

        let ended = Task {
            switch ending {
            case .stop: _ = try await recorder.stop()
            case .discard: await recorder.discard()
            }
        }
        await sharedStore.waitForClearToStart()
        recorder.sceneWillResignActive()
        recorder.sceneDidBecomeActive()
        await sharedStore.releaseClear()
        try await ended.value
        await harness.controller.settle()

        #expect(recorder.phase == .idle)
        #expect(harness.controller.activeSubject == nil)
        #expect(harness.presenter.startedSubjects.count == 1)
    }

    @Test("a recorder with no controller records normally")
    func recordingWithoutAControllerIsUnaffected() async {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        #expect(recorder.stats.pointCount == 1)
        #expect(recorder.phase == .recording)
    }
}
