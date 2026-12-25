//
//  MovementReminderUrgencyTests.swift
//  OpenHikesTests
//
//  Which reminders may break through a Focus, and how a Notification Summary
//  orders them. Asked of ``MovementReminderKind``, because a hosted test
//  cannot read a delivered banner (``MovementReminderNotifying``). A new kind
//  let through a Focus fails here until it is named as a warning.
//

import Foundation
@testable import OpenHikes
import Testing
import UserNotifications

@Suite("Movement reminder urgency")
struct MovementReminderUrgencyTests {
    private static let warnings: Set<MovementReminderKind> = [.severeWeather, .leftTheTrail, .afterDark]

    @Test("a warning about the weather, the route or the dark breaks through a Focus")
    func warningsAreTimeSensitive() {
        let raised = MovementReminderKind.allCases
            .filter { $0.interruptionLevel == .timeSensitive }

        #expect(
            Set(raised) == Self.warnings,
            "only a warning is worth interrupting a Focus, and all three must"
        )
    }

    /// `LongAutoPauseReminderTests` holds the one kind missing here.
    @Test("bookkeeping waits for the Focus to end", arguments: [
        MovementReminderKind.pauseRecording,
        MovementReminderKind.resumeRecording,
        MovementReminderKind.resumeWalk,
    ])
    func conveniencesStayActive(kind: MovementReminderKind) {
        #expect(kind.interruptionLevel == .active)
    }

    /// `.critical` overrides the ringer switch and is granted by request.
    /// `.passive` neither lights the screen nor makes a sound, and each of
    /// these is meant to be noticed.
    @Test("no kind asks for a level this app has not argued for", arguments: MovementReminderKind.allCases)
    func levelsStayInsideTheTwoChosen(kind: MovementReminderKind) {
        #expect(kind.interruptionLevel == .timeSensitive || kind.interruptionLevel == .active)
    }

    // MARK: - What a summary leads with

    @Test("the storm warning leads the summary")
    func theWeatherWarningOutranksEverything() {
        let others = MovementReminderKind.allCases.filter { $0 != .severeWeather }

        #expect(others.allSatisfy { $0.relevanceScore < MovementReminderKind.severeWeather.relevanceScore })
    }

    @Test("nothing a Focus may hold outranks something that breaks through one")
    func relevanceAgreesWithTheInterruptionLevel() throws {
        let raised = MovementReminderKind.allCases.filter { $0.interruptionLevel == .timeSensitive }
        let held = MovementReminderKind.allCases.filter { $0.interruptionLevel == .active }
        let lowestRaised = try #require(raised.map(\.relevanceScore).min())
        let highestHeld = try #require(held.map(\.relevanceScore).max())

        #expect(lowestRaised > highestHeld)
    }

    @Test("a walk going unrecorded outranks a stop being counted as moving", arguments: [
        MovementReminderKind.resumeRecording,
        MovementReminderKind.resumeWalk,
    ])
    func resumingOutranksPausing(kind: MovementReminderKind) {
        #expect(kind.relevanceScore > MovementReminderKind.pauseRecording.relevanceScore)
    }

    /// The system reads a score as a fraction, and clamps it.
    @Test("every score is inside the range the system reads", arguments: MovementReminderKind.allCases)
    func scoresAreFractions(kind: MovementReminderKind) {
        #expect((0.0...1.0).contains(kind.relevanceScore))
    }
}
