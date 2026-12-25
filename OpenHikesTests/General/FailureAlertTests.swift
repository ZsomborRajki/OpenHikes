//
//  FailureAlertTests.swift
//  OpenHikesTests
//
//  What each alert for a failure says, read off the alert UIKit puts up: what
//  failed, and under it what to do next.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Failure alert")
struct FailureAlertTests {
    /// Says what failed and has nothing to suggest.
    private struct Unadvised: LocalizedError {
        var errorDescription: String? { "It failed." }
    }

    @Test("a failed import says what may be wrong with the file")
    func aFailedImport() async throws {
        let failure = HikeImportFailure.file(.noUsablePoints)
        let map = Self.map(report: HikeImportReport(failure: failure))

        try await expectBothSentences(of: failure, over: map)
    }

    @Test("a failed search says why", arguments: [SearchFailure.Reason.offline, .throttled, .unavailable])
    func aFailedSearch(reason: SearchFailure.Reason) async throws {
        let failure = SearchFailure(reason: reason)

        try await expectBothSentences(of: failure, over: Self.map(searchFailure: failure))
    }

    @Test("a recording that failed says how to try again", arguments: [
        RecordingFailure.locationDenied,
        .storage("Disk full"),
    ])
    func aFailedRecording(failure: RecordingFailure) async throws {
        let container = try Fixture.modelContainer()
        let recorder = HikeRecorder(
            container: container,
            photoStore: PhotoStoreSandbox().store,
            source: StubRecordingLocationSource(),
            defaults: Scratch.defaults(),
            powerMonitor: PowerStateMonitor(read: { PowerState() }, observesNotifications: false),
            journalDirectory: Scratch.path(),
            automaticallyRecovers: false
        )
        recorder.fail(failure)
        let screen = RecordingView(
            recorder: recorder,
            entry: RecordingEntry(
                isLive: { false },
                start: { _ in /* nothing here taps Start */ },
                openRequests: HikeOpenRequests()
            ),
            stopQuestion: RecordingStopQuestion(recorder: recorder, endings: EventFeed()),
            mapController: MapController(),
            claimsFirstFraming: { false }
        )

        try await expectBothSentences(of: failure, over: screen.modelContainer(container))
    }

    @Test("a refused place change says what to check")
    func aRefusedPlaceChange() async throws {
        let refusal = HikePlaceRefusal.notAdded

        try await expectBothSentences(
            of: refusal,
            over: Color.clear.hikePlaceRefusalAlert(.constant(refusal))
        )
    }

    @Test("a failure with nothing to suggest keeps its title alone")
    func aFailureWithNothingToSuggest() async throws {
        let failure = Unadvised()
        let alert = try await shownAlert(
            over: Color.clear.failureAlert(isPresented: .constant(true), error: failure) {
                Button("OK", role: .cancel) { /* dismisses */ }
            }
        )

        #expect(alert == Shown(title: "It failed.", message: nil))
    }

    private struct Shown: Equatable {
        let title: String?
        let message: String?
    }

    private func expectBothSentences(
        of failure: some LocalizedError,
        over screen: some View,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let suggestion = try #require(failure.recoverySuggestion, sourceLocation: sourceLocation)
        let shown = try await shownAlert(over: screen)
        #expect(
            shown == Shown(title: failure.errorDescription, message: suggestion),
            sourceLocation: sourceLocation
        )
    }

    private func shownAlert(over screen: some View) async throws -> Shown {
        let window = try HostedWindow(screen)
        defer { window.dismiss() }
        await window.settle(until: "the alert is up") {
            (window.root?.presentedViewController as? UIAlertController)?.viewIfLoaded?.window != nil
        }
        let alert = try #require(window.root?.presentedViewController as? UIAlertController)
        return Shown(title: alert.title, message: alert.message)
    }

    /// The map screen's alerts, with nothing else to say.
    private static func map(
        report: HikeImportReport = HikeImportReport(),
        searchFailure: SearchFailure? = nil
    ) -> some View {
        Color.clear.mapScreenAlerts(
            importReport: .constant(report),
            searchFailure: .constant(searchFailure),
            startupIssue: .constant(false),
            photoCapture: .constant(PhotoCaptureState()),
            refusals: MapScreenRefusals(walkEnd: .constant(false), hikeDeletion: .constant(false))
        )
    }
}
