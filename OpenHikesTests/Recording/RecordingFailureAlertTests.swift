//
//  RecordingFailureAlertTests.swift
//  OpenHikesTests
//
//  A recording that failed with no save to retry has its alert, whatever else
//  is on screen as it fails: the recording's card offers nothing for it.
//

@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Recording failure alert")
struct RecordingFailureAlertTests {
    private static let failure = RecordingFailure.preciseLocationRequired

    private let container: ModelContainer
    private let photos = PhotoStoreSandbox()
    private let recorder: HikeRecorder
    private let question: RecordingStopQuestion
    private let screens = Screens()

    init() throws {
        container = try Fixture.modelContainer()
        recorder = HikeRecorder(
            container: container,
            photoStore: photos.store,
            source: StubRecordingLocationSource(),
            defaults: Scratch.defaults(),
            powerMonitor: PowerStateMonitor(read: { PowerState() }, observesNotifications: false),
            journalDirectory: Scratch.path(),
            automaticallyRecovers: false
        )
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
        )
    }

    /// Up, or already taken down with what was over it, which ends the
    /// failure.
    private func expectTheFailureIsSaid(in window: HostedWindow) async {
        await window.settle(until: "the failure has its alert") {
            window.alertTitle == Self.failure.errorDescription || recorder.phase == .idle
        }
    }

    @Test("every failure with no save to retry comes up as an alert", arguments: [
        RecordingFailure.lastRecordingUnsaved,
        .locationDenied,
        .preciseLocationRequired,
        .save("Disk full"),
        .storage("Disk full"),
        .storageUnavailable,
        .tooShort,
    ])
    func everyFailure(failure: RecordingFailure) async throws {
        recorder.fail(failure)
        let window = try openScreen()
        defer { window.dismiss() }

        await window.settle(until: "the alert is up") { window.alertTitle == failure.errorDescription }
    }

    /// Location can be taken away in Settings while the question waits.
    @Test("a failure that comes under Stop's question has its alert once that is answered")
    func underTheStopQuestion() async throws {
        let window = try openScreen()
        defer { window.dismiss() }
        question.isConfirmingDiscard = true
        await window.settle(until: "the question is up") { window.alertTitle != nil }

        recorder.fail(Self.failure)
        window.render()
        question.isConfirmingDiscard = false

        await expectTheFailureIsSaid(in: window)
    }

    /// A Resume on the Lock Screen can be refused while a place's screen is
    /// open.
    @Test("a failure that comes under another screen has its alert on the way back")
    func underAnotherScreen() async throws {
        let window = try openScreen()
        defer { window.dismiss() }
        screens.path = [1]
        await window.settle(until: "another screen is over it") { window.restingScreens == 2 }

        recorder.fail(Self.failure)
        window.render()
        screens.path = []

        await expectTheFailureIsSaid(in: window)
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
    /// The title of the alert in front, once it has come up.
    var alertTitle: String? {
        var top = root
        while let presented = top?.presentedViewController { top = presented }
        guard let alert = top as? UIAlertController, alert.viewIfLoaded?.window != nil,
              !alert.isBeingDismissed else { return nil }
        return alert.title
    }

    /// How many screens the stack holds, or `nil` while one is moving.
    var restingScreens: Int? {
        func stack(in controller: UIViewController) -> UINavigationController? {
            controller as? UINavigationController ?? controller.children.lazy.compactMap(stack(in:)).first
        }
        guard let shown = root.flatMap(stack(in:)), shown.transitionCoordinator == nil else { return nil }
        return shown.viewControllers.count
    }
}
