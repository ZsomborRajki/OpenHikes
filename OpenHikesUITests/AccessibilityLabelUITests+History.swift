//
//  AccessibilityLabelUITests+History.swift
//  OpenHikesUITests
//
//  What the library's *History* reads as. The ring at a row's end is hidden as
//  every row's mark is, so how much of the trail a walk covered has to be in
//  the words, and the button's tint is color alone, so it has to say it is
//  selected.
//

import XCTest

extension AccessibilityLabelUITests {
    @MainActor
    func testHistoryRowsReadAsOneElementAndTheButtonSaysItIsOn() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-walks=HalfLoop",
            ]
        )
        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        let history = element("library-history-button", in: app)
        XCTAssertTrue(history.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertEqual(history.label, "History")
        XCTAssertFalse(history.isSelected)
        showLibraryHistory(in: app)
        XCTAssertTrue(waitUntilSelected(history), "a tint alone is colour alone")

        let walk = historyRow(saying: "50 percent hiked", in: app)
        XCTAssertTrue(walk.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertTrue(
            walk.label.hasPrefix(UITestFixture.importedHikeTitle),
            "a row should lead with its trail's name, got \"\(walk.label)\""
        )
        // The seeded walk set off three days ago, so its year is this one or
        // the last.
        let year = Calendar.current.component(.year, from: .now)
        XCTAssertTrue(
            walk.label.contains("\(year)") || walk.label.contains("\(year - 1)"),
            "a row should say its date in full, got \"\(walk.label)\""
        )
        XCTAssertTrue(
            walk.label.contains("45 minutes"),
            "and how long it took, in words, got \"\(walk.label)\""
        )
    }
}
