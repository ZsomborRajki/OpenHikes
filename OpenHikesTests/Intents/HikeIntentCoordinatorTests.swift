//
//  HikeIntentCoordinatorTests.swift
//  OpenHikesTests
//
//  The recording half of the intents, through a real `HikeRecorder`: what they can
//  get wrong is believing a recording started when the recorder went to `.failed`,
//  and only the recorder gets into that state. It runs here on a stub location
//  source, and reaches neither ActivityKit nor the App Group.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import SwiftData
import Testing

@Suite("Hike intent coordinator")
final class HikeIntentCoordinatorTests {
    let container: ModelContainer
    let source = StubRecordingLocationSource()
    let clock = TestClock()
    private let directory: URL
    /// The recorder behind the last coordinator made, held so that it lives for the
    /// length of the test.
    var recorder: HikeRecorder?

    init() throws {
        container = try Fixture.modelContainer()
        directory = try Scratch.folder()
    }

    // MARK: - Starting

    @Test("starting reports a recording underway")
    func startingBeginsARecording() async throws {
        let coordinator = makeCoordinator()

        let report = try await coordinator.startRecording()

        #expect(report.isPaused == false)
        #expect(source.startCount == 1)
        await #expect(throws: Never.self) { try await coordinator.currentRecording() }
    }

    @Test("starting a second time is refused rather than restarting")
    func startingTwiceIsRefused() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()

        await #expect(throws: HikeIntentFailure.alreadyRecording) {
            try await coordinator.startRecording()
        }
        #expect(source.startCount == 1)
    }

    @Test("starting while a walk is under way is refused, naming the trail")
    func startingMidWalkIsRefused() async throws {
        let coordinator = makeCoordinator(walkUnderWay: "Ridge Loop")

        await #expect(throws: HikeIntentFailure.walking(trail: "Ridge Loop")) {
            try await coordinator.startRecording()
        }
        #expect(source.startCount == 0)
        // There is no recovery suggestion, so the description has to carry the
        // instruction as well as the reason.
        #expect(
            HikeIntentFailure.walking(trail: "Ridge Loop").errorDescription
                == "You’re hiking Ridge Loop. End the hike in OpenHikes to start recording."
        )
    }

    @Test("denied location is reported instead of a recording that never began")
    func deniedLocationSurfacesAsAFailure() async throws {
        source.authorization = .denied
        let coordinator = makeCoordinator()

        await #expect(throws: HikeIntentFailure.recording(.locationDenied)) {
            try await coordinator.startRecording()
        }
    }

    @Test("a refusal the hiker has since fixed starts on the second ask")
    func startingAgainAfterARefusalWorks() async throws {
        source.authorization = .denied
        let coordinator = makeCoordinator()
        await #expect(throws: HikeIntentFailure.recording(.locationDenied)) {
            try await coordinator.startRecording()
        }

        // Granted in Settings between the two asks.
        source.authorization = .authorized
        let report = try await coordinator.startRecording()

        #expect(report.distance.value == 0)
        #expect(source.startCount == 1)
    }

    @Test("an unasked location permission is visible before starting")
    func undecidedAuthorizationIsReportedUpFront() {
        source.authorization = .notDetermined

        #expect(makeCoordinator().authorization == .undecided)
    }

    /// `CLAuthorizationStatus` calls this authorized, and starting on it still
    /// meets a prompt that only the foreground can show.
    @Test("reduced accuracy is not reported as a grant to record on")
    func reducedAccuracyIsItsOwnAnswer() {
        source.hasFullAccuracy = false

        let coordinator = makeCoordinator()

        #expect(coordinator.authorization == .reducedAccuracy)
        #expect(coordinator.authorization.needsForeground)
    }

    /// The system can launch the app only to perform an intent, and that launch is
    /// in `.recovering` from the start, with something to recover or not.
    @Test("a recovering launch is waited out rather than reported as busy")
    func aRecoveringLaunchIsWaitedOut() async throws {
        let coordinator = makeCoordinator(automaticallyRecovers: true)

        let report = try await coordinator.startRecording()

        #expect(report.isPaused == false)
        #expect(source.startCount == 1)
    }

    // MARK: - Pausing and resuming

    @Test("pausing reports the distance walked so far")
    func pausingReportsProgress() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()
        walk()

        let report = try await coordinator.pauseRecording()

        #expect(report.isPaused)
        #expect(report.distance.value > 0)
        #expect(report.elapsed > 0)
    }

    @Test("pausing nothing is refused")
    func pausingWithoutARecordingIsRefused() async {
        let coordinator = makeCoordinator()

        await #expect(throws: HikeIntentFailure.noActiveRecording) {
            try await coordinator.pauseRecording()
        }
    }

    @Test("resuming a paused recording puts the GPS back on")
    func resumingRestartsTheSensors() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()
        walk()
        _ = try await coordinator.pauseRecording()
        await settleJournal()

        let report = try await coordinator.resumeRecording()

        #expect(report.isPaused == false)
        #expect(source.startCount == 2)
    }

    @Test("resuming a recording that is running is refused")
    func resumingARunningRecordingIsRefused() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()

        await #expect(throws: HikeIntentFailure.notPaused) {
            try await coordinator.resumeRecording()
        }
    }

    // MARK: - The control

    @Test("the control action starts and then stops the recording")
    func controlTogglesTheRecording() async throws {
        let coordinator = makeCoordinator()

        let startOutcome = try await coordinator.toggleHikeRecording(
            canPromptForLocation: false
        )
        #expect(startOutcome == .completed)
        #expect(source.startCount == 1)
        walk()

        let stopOutcome = try await coordinator.toggleHikeRecording(
            canPromptForLocation: false
        )
        #expect(stopOutcome == .completed)
        await #expect(throws: HikeIntentFailure.noActiveRecording) {
            try await coordinator.currentRecording()
        }
        #expect(try await coordinator.lastOuting().distance.value > 0)
    }

    @Test("the control opens the app for an unasked location permission")
    func controlDefersAnUnaskedPermission() async throws {
        source.authorization = .notDetermined
        let coordinator = makeCoordinator()

        let outcome = try await coordinator.toggleHikeRecording(
            canPromptForLocation: false
        )

        #expect(outcome == .requiresForegroundAuthorization)
        #expect(source.startCount == 0)
    }

    @Test("the control opens the app for a reduced-accuracy grant too")
    func controlDefersReducedAccuracy() async throws {
        source.hasFullAccuracy = false
        let coordinator = makeCoordinator()

        let outcome = try await coordinator.toggleHikeRecording(
            canPromptForLocation: false
        )

        #expect(outcome == .requiresForegroundAuthorization)
        #expect(source.startCount == 0)
    }

    /// The toggle reports only once the hiker has answered the prompt, here with
    /// Allow, as the stub's callback delivers it.
    @Test("a foregrounded control action asks rather than deferring again", .timeLimit(.minutes(1)))
    func controlStartsOnceForegrounded() async throws {
        source.authorization = .notDetermined
        let coordinator = makeCoordinator()

        let toggling = Task {
            try await coordinator.toggleHikeRecording(canPromptForLocation: true)
        }
        await settleDelegateHop(until: "the control's start to put up the prompt") {
            self.source.authorizationRequests == 1
        }
        source.authorization = .authorized
        recorder?.locationManagerDidChangeAuthorization(CLLocationManager())

        #expect(try await toggling.value == .completed)
        #expect(source.authorizationRequests == 1)
        #expect(recorder?.sessionID != nil)
    }

    /// The toggle reads the phase before it delegates to a start, so it has to
    /// wait out the recovery itself.
    @Test("a recovering launch is waited out by the control too")
    func controlWaitsOutARecoveringLaunch() async throws {
        let coordinator = makeCoordinator(automaticallyRecovers: true)

        let outcome = try await coordinator.toggleHikeRecording(
            canPromptForLocation: false
        )

        #expect(outcome == .completed)
        #expect(source.startCount == 1)
    }

    // MARK: - Reporting on a live recording

    @Test("no recording means no progress to report")
    func noRecordingHasNoProgress() async {
        let coordinator = makeCoordinator()

        await #expect(throws: HikeIntentFailure.noActiveRecording) {
            try await coordinator.currentRecording()
        }
    }

    @Test("a recording still waiting for its first fix already counts")
    func aRecordingWaitingForAFixIsReported() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()

        let report = try await coordinator.currentRecording()
        #expect(report.distance.value == 0)
    }

    // MARK: - Harness

    func makeCoordinator(
        calendar: Calendar = Calendar(identifier: .gregorian),
        automaticallyRecovers: Bool = false,
        walkUnderWay: String? = nil,
        sharedStateStore: (any RecordingSharedStateStoring)? = nil
    ) -> HikeIntentCoordinator {
        let instance = HikeRecorder(
            container: container,
            source: source,
            defaults: Scratch.defaults(),
            powerMonitor: PowerStateMonitor(
                read: { PowerState() },
                observesNotifications: false
            ),
            sharedStateStore: sharedStateStore,
            journalDirectory: directory,
            clock: clock.read,
            journalFlushDelay: .zero,
            automaticallyRecovers: automaticallyRecovers
        )
        recorder = instance
        return HikeIntentCoordinator(
            recorder: instance,
            container: container,
            calendar: calendar,
            clock: clock.read,
            walkUnderWay: { walkUnderWay }
        )
    }

    /// Two fixes a minute and 200-odd meters apart, which the distance accumulator
    /// takes for walking and not for standing still.
    func walk() {
        source.deliver(fix(latitude: 47.6300))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.6320))
    }

    func fix(latitude: Double) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(
                latitude: latitude,
                longitude: 12.8600
            ),
            altitude: 600,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: clock.now
        )
    }

    /// The GPS stops only once the pause is in the journal, and a resume reopens
    /// the same file.
    private func settleJournal() async {
        await settleDelegateHop(until: "the pause to stop the GPS") { self.source.stopCount > 0 }
    }
}
