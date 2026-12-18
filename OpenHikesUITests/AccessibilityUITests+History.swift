//
//  AccessibilityUITests+History.swift
//  OpenHikesUITests
//
//  The library's *History*: the button, the months and the rows. In the
//  sweep from the day it exists, as *Totals* was.
//

import XCTest

extension AccessibilityUITests {
    /// A timed file and a walk along it, so the list has a row of each kind:
    /// one that ends with its chevron and one with a coverage ring before it.
    @MainActor
    func testLibraryHistoryPassesAccessibilityAudit() throws {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-walks=HalfLoop",
            ]
        )
        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        showLibraryHistory(in: app)
        XCTAssertTrue(
            historyRow(saying: "50 percent hiked", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the walk's row should be listed before the audit looks"
        )

        try audit(app)
    }
}
