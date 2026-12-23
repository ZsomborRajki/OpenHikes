//
//  OpenHikesUITests+DeleteFromScreen.swift
//  OpenHikesUITests
//
//  *Delete Hike* at the foot of a hike's own screen. The pop that takes the
//  screen away draws it once more over a row the store no longer holds, where
//  reading a column not yet decoded crashes: see
//  ``Hike/resolveDecodedColumns()``. The list's swipe has no such screen up.
//

import XCTest

extension OpenHikesUITests {
    /// The hike needs a change that the deletion commits first. On a device
    /// opening a new hike writes one, its surface and difficulty, which no UI
    /// launch fetches; *Follow* is a write of the same kind.
    @MainActor
    func testDeletingAHikeFromItsOwnScreen() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
        ])
        openHikeDetail(in: app)

        let follow = element("follow-trail-toggle", in: app)
        XCTAssertTrue(follow.waitForExistence(timeout: UITestTimeout.existence))
        let following = follow.value as? String
        follow.tap()
        XCTAssertTrue(
            waitUntilValueChanges(from: following, on: follow),
            "Follow should switch, which writes the hike"
        )

        scrollToTap(element("hike-delete", in: app), in: app, attempts: 15)
        confirmDestructive(
            "Delete Hike",
            in: app,
            failureMessage: "Delete Hike should ask before taking the hike"
        )

        let screen = app.navigationBars[UITestFixture.importedHikeTitle]
        XCTAssertTrue(
            screen.waitForNonExistence(timeout: UITestTimeout.existence),
            "the hike's screen should go with the hike"
        )
        XCTAssertTrue(
            element("map-sheet", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the sheet should be back at its root once the hike's screen has gone"
        )
        XCTAssertEqual(
            app.state,
            .runningForeground,
            "deleting a hike from its own screen must not take the app down"
        )
    }
}
