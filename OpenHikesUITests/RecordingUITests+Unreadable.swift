//
//  RecordingUITests+Unreadable.swift
//  OpenHikesUITests
//
//  An interrupted recording that this launch cannot read:
//  `--ui-test-unreadable-recording`.
//

import XCTest

extension RecordingUITests {
    /// The capsule stands where the record button does, so there is no Start
    /// over the walk until the hiker has discarded it. This launch never reads
    /// it, so what a later read brings back is the unit tests' to hold.
    @MainActor
    func testAnUnreadableRecordingHoldsEveryStartUntilItIsDiscarded() {
        let app = launchWithUnreadableRecording()
        let record = element("record-hike-button", in: app)
        XCTAssertFalse(record.exists, "nothing may start over a walk that is still on disk")
        openUnreadableRecording(in: app)

        tapWhenReady(element("recording-read-again", in: app))
        XCTAssertTrue(
            element("recording-unreadable", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "trying again should not lose the walk"
        )

        tapWhenReady(app.buttons["Discard Recording"])
        let question = app.alerts["Discard this recording?"]
        XCTAssertTrue(
            question.waitForExistence(timeout: UITestTimeout.navigation),
            "discarding should ask before throwing a walk away"
        )
        question.buttons["Discard Recording"].tap()

        XCTAssertTrue(
            record.waitForExistence(timeout: UITestTimeout.navigation),
            "with the walk discarded, a new one can start"
        )
    }
}

extension XCTestCase {
    @MainActor
    func launchWithUnreadableRecording() -> XCUIApplication {
        let app = launchWithLocation(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-seed-recording=\(ScreenshotUITests.routeFixture)",
            "--ui-test-unreadable-recording",
        ])
        answerLaunchPrompt(in: app)
        return app
    }

    /// The recording's screen, through the capsule on the map.
    @MainActor
    func openUnreadableRecording(in app: XCUIApplication) {
        let status = element("activity-capsule-status", in: app)
        expectLabel(status, contains: "Needs Attention")
        tapWhenReady(status)
        XCTAssertTrue(
            element("recording-unreadable", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the recording's screen should say that the walk cannot be read"
        )
    }
}
