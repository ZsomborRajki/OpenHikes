//
//  BackgroundTrackingOutcomeTests.swift
//  OpenHikesTests
//
//  What the background-tracking switch can say about itself afterwards. Which
//  CoreLocation calls the tracker makes is `BackgroundTrackingTests`'s.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import SwiftData
import Testing

@Suite("Background tracking outcome")
final class BackgroundTrackingOutcomeTests {
    private let container: ModelContainer
    private let defaults: UserDefaults
    private let monitor = StubLocationMonitor()
    // periphery:ignore - assigned and never read on purpose; it is the strong
    // reference that keeps the tracker alive while the monitor holds its
    // delegate weakly, exactly as CoreLocation does.
    private var retainedTracker: BackgroundTrailTracker?

    init() throws {
        container = try Fixture.modelContainer()
        defaults = Scratch.defaults()
    }

    private func makeTracker() -> BackgroundTrailTracker {
        let newTracker = BackgroundTrailTracker(container: container, monitor: monitor, defaults: defaults)
        retainedTracker = newTracker
        return newTracker
    }

    // MARK: The refusal the switch has to report

    /// `requestAlwaysAuthorization` shows nothing on a refused install, so the
    /// switch has to send the hiker to Settings.
    @Test("a refused install says so")
    func deniedNeedsSettings() {
        monitor.authorization = .denied
        let tracker = makeTracker()

        #expect(tracker.setEnabled(true) == .needsSettings)
    }

    @Test("a refused install is not asked again")
    func deniedDoesNotRequest() {
        monitor.authorization = .denied
        let tracker = makeTracker()

        tracker.setEnabled(true)

        #expect(monitor.alwaysAccessRequests == 0)
    }

    // MARK: The cases that are not a refusal

    /// The switch stays on under the prompt: turning itself off would answer
    /// it for the hiker.
    @Test("an unanswered install waits for the prompt")
    func notDeterminedAwaitsPrompt() {
        monitor.authorization = .notDetermined
        let tracker = makeTracker()

        #expect(tracker.setEnabled(true) == .awaitingPrompt)
        #expect(monitor.alwaysAccessRequests == 1)
    }

    @Test("a When In Use install waits for the upgrade prompt")
    func whenInUseAwaitsPrompt() {
        monitor.authorization = .whenInUse
        let tracker = makeTracker()

        #expect(tracker.setEnabled(true) == .awaitingPrompt)
        #expect(monitor.alwaysAccessRequests == 1)
    }

    @Test("an install that already granted Always is settled")
    func alwaysIsSettled() {
        monitor.authorization = .always
        let tracker = makeTracker()

        #expect(tracker.setEnabled(true) == .settled)
    }

    @Test("turning it off settles even with no grant at all")
    func disablingAlwaysSettles() {
        monitor.authorization = .denied
        let tracker = makeTracker()

        #expect(tracker.setEnabled(false) == .settled)
    }
}
