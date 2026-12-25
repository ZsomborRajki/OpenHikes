//
//  RecordingFailureAlertTests.swift
//  OpenHikesTests
//
//  A recording that failed with no save to retry has its alert, whatever else
//  is on screen as it fails: the recording's card offers nothing for it.
//

import CoreLocation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Recording failure alert")
struct RecordingFailureAlertTests {
    private static let preciseLocationNeeded = "Precise Location is needed to record a hike."

    private let container: ModelContainer
    private let source = StubRecordingLocationSource()
    private let recorder: HikeRecorder
    private let question: RecordingStopQuestion
    private let screens = Screens()

    init() throws {
        container = try Fixture.modelContainer()
        recorder = Fixture.recorder(in: container, source: source)
        question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())
    }

    /// The recording's screen in a stack, with Stop's question outside it, as
    /// the map sheet has them.
    private func openScreen() throws -> HostedWindow {
        let screen = RecordingView(
            recorder: recorder,
            entry: RecordingEntry(
                isLive: { false },
                start: { _ in /* nothing here taps Start */ },
                openRequests: HikeOpenRequests()
            ),
            stopQuestion: question,
            mapController: MapController(),
            claimsFirstFraming: { false }
        )
        return try HostedWindow(
            StackProbe(screens: screens, root: screen)
                .recordingStopAlerts(MapControlModals(), from: .mapSheet, question: question)
                .modelContainer(container)
                // Where *Keep Screen On* is off, so the screen claims nothing
                // of the app's display.
                .defaultAppStorage(Scratch.defaults())
        )
    }

    /// Turns Precise Location off, as Settings does, under a recording.
    private func turnPreciseLocationOff() async {
        source.hasFullAccuracy = false
        recorder.locationManagerDidChangeAuthorization(CLLocationManager())
        await settleDelegateHop(until: "the recording has failed") {
            recorder.phase == .failed(.preciseLocationRequired)
        }
    }

    /// *OK* is the way out of the failure: the same recording is paused, and
    /// Stop can save it or throw it away.
    private func expectOKLeavesTheRecordingPaused(in window: HostedWindow) async throws {
        let session = try #require(recorder.sessionID)
        try await window.pressOK(on: Self.preciseLocationNeeded, until: "the recording is paused") {
            recorder.phase == .paused
        }
        #expect(recorder.sessionID == session)
        #expect(recorder.isStoppable)
    }

    @Test("every failure with no save to retry comes up as an alert", arguments: [
        RecordingFailure.lastRecordingUnsaved,
        .locationDenied,
        .preciseLocationRequired,
        .save,
        .storage,
        .storageUnavailable,
        .tooShort,
    ])
    func everyFailure(failure: RecordingFailure) async throws {
        recorder.fail(failure)
        let window = try openScreen()
        defer { window.dismiss() }

        await window.settle(until: "the alert is up") { window.shownAlert?.title == failure.errorDescription }
    }

    /// The hiker can go to Settings and back with the question open.
    @Test("a failure under Stop's question has its alert, and OK leaves the recording paused")
    func underTheStopQuestion() async throws {
        await recorder.start()
        let window = try openScreen()
        defer { window.dismiss() }
        question.isConfirmingDiscard = true
        await window.settle(until: "the question is up") { window.shownAlert != nil }

        await turnPreciseLocationOff()
        window.render()
        await settleDelegateHop()
        // Over the question, or once that is answered.
        if window.frontAlert?.title != Self.preciseLocationNeeded { question.isConfirmingDiscard = false }

        try await expectOKLeavesTheRecordingPaused(in: window)
    }

    @Test("a Stop that could not read the recording says so, and offers to keep recording")
    func stopThatCouldNotRead() async throws {
        await recorder.start()
        let journal = try #require(recorder.journal)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: journal.journalURL.path)
        let window = try openScreen()
        defer { window.dismiss() }

        await question.ask()

        await window.settle(until: "the question is up") { window.shownAlert != nil }
        let alert = try #require(window.shownAlert)
        #expect(alert.title == "Your recording can’t be read right now.")
        #expect(alert.message?.hasPrefix("Keep recording and try again in a moment.") == true)
        #expect(Set(alert.actions.compactMap(\.title)) == ["Discard Recording", "Keep Recording"])
    }

    @Test("a failure under a screen opened over the recording's has its alert on the way back")
    func underAnotherScreen() async throws {
        await recorder.start()
        let window = try openScreen()
        defer { window.dismiss() }
        screens.path = [1]
        await window.settle(until: "another screen is over it") { window.restingScreens == 2 }

        await turnPreciseLocationOff()
        window.render()
        screens.path = []

        try await expectOKLeavesTheRecordingPaused(in: window)
        await window.settle(until: "the recording's screen is back") { window.restingScreens == 1 }
    }
}

@Observable
private final class Screens {
    var path: [Int] = []
}

private struct StackProbe<Root: View>: View {
    @Bindable var screens: Screens
    let root: Root

    var body: some View {
        NavigationStack(path: $screens.path) {
            root.navigationDestination(for: Int.self) { _ in Text(verbatim: "Place") }
        }
    }
}

private extension HostedWindow {
    /// How many screens the stack holds, or `nil` while one is moving.
    var restingScreens: Int? {
        func stack(in controller: UIViewController) -> UINavigationController? {
            controller as? UINavigationController ?? controller.children.lazy.compactMap(stack(in:)).first
        }
        guard let shown = root.flatMap(stack(in:)), shown.transitionCoordinator == nil else { return nil }
        return shown.viewControllers.count
    }
}
