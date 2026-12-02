//
//  HikeLinkUITests.swift
//  OpenHikesUITests
//
//  *Share Link* and *Stop Sharing Link*, end to end, against the stand-in
//  for the links' records (`--ui-test-hike-link=<scenario>`): the share
//  sheet comes up holding the link once it is made, a failure says why, and
//  a hike with a link offers to stop it.
//
//  What goes in the document, and what the hike is left naming, are
//  `HikeLinkDocumentTests` and `HikeLinkRequestTests`.
//

import XCTest

nonisolated final class HikeLinkUITests: XCTestCase {
    @MainActor
    private func launchWithHike(scenario: String) -> XCUIApplication {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-hike-link=\(scenario)",
            ]
        )
        openHikeDetail(in: app)
        return app
    }

    @MainActor
    private func chooseFromShareMenu(_ item: String, in app: XCUIApplication) {
        let menu = app.buttons["hike-share-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: UITestTimeout.existence), "Share should be a menu")
        menu.tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: UITestTimeout.existence), "the menu should offer \(item)")
        button.tap()
    }

    /// The system share sheet's *Copy*, which it always offers, as a cell
    /// of the sheet iOS draws for the app.
    @MainActor
    private func shareSheetCopy(in app: XCUIApplication) -> XCUIElement {
        app.otherElements["ActivityListView"].cells["Copy"]
    }

    @MainActor
    func testSharingALinkOpensTheShareSheetAndStoppingTakesItAway() {
        let app = launchWithHike(scenario: "slow")
        chooseFromShareMenu("hike-share-link", in: app)

        // The tile turning meanwhile is not asserted: a menu's button does not
        // report its value to XCUITest as it changes.
        let menu = app.buttons["hike-share-menu"]
        let copy = shareSheetCopy(in: app)
        XCTAssertTrue(
            copy.waitForExistence(timeout: UITestTimeout.navigation),
            "the share sheet should come up holding the link once it is made"
        )
        copy.tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: UITestTimeout.navigation), "Copy should close the sheet")

        chooseFromShareMenu("hike-stop-sharing-link", in: app)
        let question = app.alerts["Stop Sharing Link?"]
        XCTAssertTrue(question.waitForExistence(timeout: UITestTimeout.existence), "stopping should ask first")
        question.buttons["Stop Sharing"].tap()

        menu.tap()
        XCTAssertTrue(app.buttons["hike-share-link"].waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertFalse(
            app.buttons["hike-stop-sharing-link"].exists,
            "a hike whose links are stopped has nothing left to stop"
        )
    }

    @MainActor
    func testALinkMadeAtOnceStillOpensTheShareSheet() {
        let app = launchWithHike(scenario: "seeded")
        chooseFromShareMenu("hike-share-link", in: app)
        XCTAssertTrue(
            shareSheetCopy(in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "a link made while the menu is still closing should still open the share sheet"
        )
    }

    @MainActor
    func testAFailedSaveSaysWhy() {
        let app = launchWithHike(scenario: "unreachable")
        chooseFromShareMenu("hike-share-link", in: app)
        let failure = app.alerts["Couldn’t reach iCloud."]
        XCTAssertTrue(failure.waitForExistence(timeout: UITestTimeout.navigation), "a failed save should say why")
        failure.buttons["OK"].tap()
        XCTAssertTrue(failure.waitForNonExistence(timeout: UITestTimeout.navigation), "OK should close it")
    }
}
