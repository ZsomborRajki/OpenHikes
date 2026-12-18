//
//  WalkUITests+LibraryHistory.swift
//  OpenHikesUITests
//
//  The library's *History*: the button under the picker turns the list of
//  hikes into the hiker's activities and back, and each row opens the screen
//  the activity already has. See `MapSheetHistorySection.swift`.
//
//  An `extension`, for the reason every `Suite+Something.swift` is one.
//

import XCTest

extension WalkUITests {
    /// The bundled track carries a clock, so it is an activity itself, and
    /// the seeded walk along it is a second one: a row each.
    @MainActor
    func testHistoryTurnsTheLibraryIntoActivitiesAndBack() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-walks=HalfLoop",
        ])
        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        let history = element("library-history-button", in: app)
        XCTAssertTrue(history.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertFalse(history.isSelected, "the library opens on its hikes")
        history.tap()

        let walk = historyRow(saying: "50 percent hiked", in: app)
        XCTAssertTrue(
            walk.waitForExistence(timeout: UITestTimeout.navigation),
            "the walk along the trail should be an activity"
        )
        XCTAssertTrue(waitUntilSelected(history), "the button says why the list changed")
        XCTAssertEqual(
            app.descendants(matching: .any).matching(identifier: "history-row").count,
            2,
            "the timed file and the walk along it are a row each"
        )
        XCTAssertTrue(
            element("library-totals-button", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "Totals stands where the order stood"
        )

        walk.tap()
        XCTAssertTrue(
            app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.navigation),
            "a walk's row should open its summary"
        )
        popScreen(in: app)
        XCTAssertTrue(
            walk.waitForExistence(timeout: UITestTimeout.navigation),
            "Back should be the history, not the hikes"
        )
        XCTAssertTrue(history.isSelected)

        let recorded = app.descendants(matching: .any)
            .matching(identifier: "history-row")
            .matching(NSPredicate(format: "NOT (label CONTAINS %@)", "percent hiked"))
            .firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: UITestTimeout.existence))
        recorded.tap()
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle]
                .waitForExistence(timeout: UITestTimeout.navigation),
            "a timed hike's row should open the hike"
        )
        popScreen(in: app)

        XCTAssertTrue(history.waitForExistence(timeout: UITestTimeout.navigation))
        history.tap()
        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app, timeout: UITestTimeout.navigation)
        XCTAssertFalse(history.isSelected, "off again, the hikes are back")
        XCTAssertTrue(
            element("hike-order-button", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "and so is their order"
        )
    }
}

extension XCTestCase {
    /// A row of the library's history, by something its spoken label says.
    ///
    /// ``LibraryHistoryRow`` is one combined element, as every composite row
    /// is, so its title and its figures are one label.
    @MainActor
    func historyRow(saying words: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "history-row")
            .matching(NSPredicate(format: "label CONTAINS %@", words))
            .firstMatch
    }

    /// Turns the library's *History* on and waits for its first row.
    @MainActor
    func showLibraryHistory(in app: XCUIApplication) {
        let history = element("library-history-button", in: app)
        XCTAssertTrue(history.waitForExistence(timeout: UITestTimeout.existence))
        history.tap()
        XCTAssertTrue(
            element("history-row", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the history should list the library's activities"
        )
    }
}
