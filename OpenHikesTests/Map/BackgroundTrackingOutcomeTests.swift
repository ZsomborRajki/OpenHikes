//
//  BackgroundTrackingOutcomeTests.swift
//  OpenHikesTests
//
//  What the background-tracking switch can say about itself afterwards. Which
//  CoreLocation calls the tracker makes is `BackgroundTrackingTests`'s.
//

@testable import OpenHikes
import Testing

@Suite("Background tracking outcome")
final class BackgroundTrackingOutcomeTests {
    private let fixture: TrackerFixture

    private var monitor: StubLocationMonitor { fixture.monitor }

    init() throws {
        fixture = try TrackerFixture()
    }

    // MARK: The refusal the switch has to report

    /// `requestAlwaysAuthorization` shows nothing on a refused install, so the
    /// switch has to send the hiker to Settings.
    @Test("a refused install says so")
    func deniedNeedsSettings() {
        monitor.authorization = .denied
        let tracker = fixture.launch()

        #expect(tracker.setEnabled(true) == .needsSettings)
    }

    @Test("a refused install is not asked again")
    func deniedDoesNotRequest() {
        monitor.authorization = .denied
        let tracker = fixture.launch()

        tracker.setEnabled(true)

        #expect(monitor.alwaysAccessRequests == 0)
    }

    // MARK: The cases that are not a refusal

    /// The switch stays on under the prompt: turning itself off would answer
    /// it for the hiker.
    @Test("an unanswered install waits for the prompt")
    func notDeterminedAwaitsPrompt() {
        monitor.authorization = .notDetermined
        let tracker = fixture.launch()

        #expect(tracker.setEnabled(true) == .awaitingPrompt)
        #expect(monitor.alwaysAccessRequests == 1)
    }

    @Test("a When In Use install waits for the upgrade prompt")
    func whenInUseAwaitsPrompt() {
        monitor.authorization = .whenInUse
        let tracker = fixture.launch()

        #expect(tracker.setEnabled(true) == .awaitingPrompt)
        #expect(monitor.alwaysAccessRequests == 1)
    }

    @Test("an install that already granted Always is settled")
    func alwaysIsSettled() {
        monitor.authorization = .always
        let tracker = fixture.launch()

        #expect(tracker.setEnabled(true) == .settled)
    }

    @Test("turning it off settles even with no grant at all")
    func disablingAlwaysSettles() {
        monitor.authorization = .denied
        let tracker = fixture.launch()

        #expect(tracker.setEnabled(false) == .settled)
    }
}
