//
//  OrientationUITests+History.swift
//  OpenHikesUITests
//
//  The library's *History* through a turn of the phone: the list is still
//  the history after it, both ways round.
//
//  An `extension` for the reason `OrientationUITests+Gallery` is one.
//

import XCTest

extension OrientationUITests {
    /// The list is drawn in the sheet in portrait and in the side panel in
    /// landscape, so a turn builds it again. A switch the list kept itself
    /// would come back off, and the hiker would be looking at their hikes
    /// under a button they had just turned on — see ``ShownHistory``.
    @MainActor
    func testLibraryHistorySurvivesRotation() {
        addTeardownBlock {
            await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        }
        let app = launchUpright(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-walks=HalfLoop",
        ])
        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        showLibraryHistory(in: app)
        let history = element("library-history-button", in: app)
        let walk = historyRow(saying: "50 percent hiked", in: app)
        XCTAssertTrue(walk.waitForExistence(timeout: UITestTimeout.existence))

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForLandscape(app))
        XCTAssertTrue(
            walk.waitForExistence(timeout: UITestTimeout.navigation),
            "turning to landscape keeps the history"
        )
        XCTAssertTrue(waitUntilSelected(history))

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitForPortrait(app))
        XCTAssertTrue(
            walk.waitForExistence(timeout: UITestTimeout.navigation),
            "and turning back does too"
        )
        XCTAssertTrue(waitUntilSelected(history))
    }
}
