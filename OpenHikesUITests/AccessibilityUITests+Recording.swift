//
//  AccessibilityUITests+Recording.swift
//  OpenHikesUITests
//
//  The recording screen, swept with its live figures.
//

import XCTest

extension AccessibilityUITests {
    /// A hiker uses this screen without looking at it, so its live numbers have
    /// to be readable and its phase announced.
    @MainActor
    func testRecordingScreenIsReadable() throws {
        let app = launchWithLocation(arguments: ["--ui-test-expanded-sheet"])
        startRecording(in: app)

        let phase = element("recording-phase", in: app)
        XCTAssertTrue(
            phase.waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertFalse(
            phase.label.isEmpty,
            "the phase dot is a colour, so the word beside it has to be spoken"
        )

        let points = element("recording-point-count", in: app)
        XCTAssertTrue(
            points.waitForExistence(timeout: UITestTimeout.existence)
        )
        XCTAssertEqual(points.label, "Points")
        XCTAssertFalse(
            (points.value as? String ?? "").isEmpty,
            "the count is the row's value, so it has to be spoken with the label"
        )

        // Captioned "Avg Speed", which a voice would have to guess at, and
        // spoken in full. The drawn caption is still in the tree, as a child
        // XCUITest lists and VoiceOver does not stop on, so only the row itself
        // is asked about.
        let averageSpeed = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Average Speed"))
            .firstMatch
        XCTAssertTrue(
            averageSpeed.waitForExistence(timeout: UITestTimeout.existence),
            "the live average should be spoken in full"
        )
        XCTAssertFalse(
            (averageSpeed.value as? String ?? "").isEmpty,
            "with its speed, or the dash before one, as the value"
        )
        for clock in ["Duration", "Moving"] {
            let figure = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", clock))
                .firstMatch
            XCTAssertTrue(figure.waitForExistence(timeout: UITestTimeout.existence), "\(clock) should be spoken")
            let spoken = figure.value as? String ?? ""
            XCTAssertTrue(spoken.contains("second"), "\(clock) should have its units in words, not \"\(spoken)\"")
        }

        try audit(app)
    }

    @MainActor
    func testUnreadableRecordingIsReadable() throws {
        let app = launchWithUnreadableRecording()
        openUnreadableRecording(in: app)

        try audit(app)
    }
}
