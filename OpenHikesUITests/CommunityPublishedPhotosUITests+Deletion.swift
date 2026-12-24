//
//  CommunityPublishedPhotosUITests+Deletion.swift
//  OpenHikesUITests
//
//  The delete question's other answers, for a published hike that sent
//  photographs after it: each opens a removal request over the sheet as the
//  question goes away, and the hike stays.
//

import XCTest

extension CommunityPublishedPhotosUITests {
    /// The photographs' request from the hike's own screen, and the hike's from
    /// its row in the list.
    @MainActor
    func testTheDeleteQuestionOpensEachRemovalRequestAndKeepsTheHike() {
        let app = shareTheImportedHike(scenario: .published, extraArguments: ["--ui-test-seed-photos=2"])
        // Out and in again, which is what finds the hike published.
        popScreen(in: app)
        openHikeDetail(in: app)
        sendOnePhotographAgain(in: app)

        scrollToTap(element("hike-delete", in: app), in: app, attempts: 15)
        XCTAssertTrue(
            app.buttons["Ask for Removal First"].waitForExistence(timeout: UITestTimeout.navigation),
            "a published hike should be offered its own removal before it is deleted"
        )
        openAndCloseRequest("Ask for Photo Removal", in: app)
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle].exists,
            "asking first should leave the hike's screen where it was"
        )

        popScreen(in: app)
        let row = awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        row.swipeLeft()
        tapWhenReady(app.buttons["Delete"])
        openAndCloseRequest("Ask for Removal", in: app)
        XCTAssertTrue(row.exists, "asking first should leave the hike in the list")
    }

    /// Everything went with the hike, so the form opens with both photographs
    /// left out, and a tap puts one back.
    @MainActor
    private func sendOnePhotographAgain(in app: XCUIApplication) {
        tapWhenReady(element("community-share-button", in: app))
        tapWhenReady(element("community-add-photos-button", in: app))
        let tile = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "community-share-photo-tile-"))
            .firstMatch
        tapWhenReady(tile, timeout: UITestTimeout.existence)
        let count = element("community-photos-count", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { count.value as? String == "1" },
            "a photograph put back should be the one that is sent"
        )
        tapWhenReady(element("community-photos-confirm", in: app))
        XCTAssertTrue(
            element("community-photos-sent", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the photograph should have been sent"
        )
        app.buttons["community-send-dismiss"].tap()
    }

    /// Taps the question's button for the request, and closes the form it opens.
    @MainActor
    private func openAndCloseRequest(_ title: String, in app: XCUIApplication) {
        tapWhenReady(app.buttons["\(title) First"])
        let form = app.navigationBars[title]
        XCTAssertTrue(
            form.waitForExistence(timeout: UITestTimeout.navigation),
            "\(title) First should open that request"
        )
        XCTAssertTrue(
            app.buttons["\(title) First"].waitForNonExistence(timeout: UITestTimeout.navigation),
            "and the question should be gone"
        )
        form.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(
            form.waitForNonExistence(timeout: UITestTimeout.navigation),
            "the request should close again"
        )
    }
}
