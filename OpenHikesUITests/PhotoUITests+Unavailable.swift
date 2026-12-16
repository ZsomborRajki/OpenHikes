//
//  PhotoUITests+Unavailable.swift
//  OpenHikesUITests
//
//  A photograph that cannot be drawn, among ones that can: the gallery around
//  it works as it does around any other, and what its page offers is within
//  reach.
//

import XCTest

extension PhotoUITests {
    /// The bars stay away from one page to the next, so a page with no
    /// photograph on it has to bring them back as one with a photograph does,
    /// or it has no way out but a swipe.
    @MainActor
    func testATapBringsTheBarsBackOnAPhotoThatIsNotHere() {
        let app = openGallery(whoseLastFileIs: "missing")
        photoGallery(in: app).tap()
        XCTAssertTrue(
            app.navigationBars["1 of 2"].waitForNonExistence(timeout: UITestTimeout.navigation),
            "precondition: a tap clears the bars away"
        )

        photoGallery(in: app).swipeLeft()
        let notice = element("photo-not-on-this-device", in: app)
        XCTAssertTrue(notice.waitForExistence(timeout: UITestTimeout.navigation), "precondition: no file on page two")
        XCTAssertFalse(app.navigationBars["2 of 2"].exists, "precondition: the bars are still away")

        notice.tap()

        XCTAssertTrue(
            app.navigationBars["2 of 2"].waitForExistence(timeout: UITestTimeout.navigation),
            "a tap should bring the bars back on a page with no photograph too"
        )
        closePhotoGallery(in: app)
    }

    /// Under the caption there is nothing to press, and an unreadable file's
    /// page is the one that has to be acted on.
    @MainActor
    func testAnUnreadablePhotoCanBeRemovedWithTheCaptionUp() {
        let app = openGallery(whoseLastFileIs: "unreadable")
        swipeToPhoto(2, of: 2, in: app)
        let remove = element("photo-remove-button", in: app)
        XCTAssertTrue(remove.waitForExistence(timeout: UITestTimeout.navigation), "a spoiled file should say so")
        let caption = element("photo-credit", in: app)
        XCTAssertTrue(caption.exists, "precondition: the caption is up")
        XCTAssertLessThan(remove.frame.maxY, caption.frame.minY, "Remove Photo should stand clear of the caption")
        XCTAssertLessThan(element("photo-retry-button", in: app).frame.maxY, caption.frame.minY)

        remove.tap()

        XCTAssertTrue(
            app.navigationBars["1 of 1"].waitForExistence(timeout: UITestTimeout.navigation),
            "Remove Photo should take the spoiled one out of the hike"
        )
    }

    @MainActor
    private func openGallery(whoseLastFileIs state: String) -> XCUIApplication {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-photos=2",
            "--ui-test-last-photo-file=\(state)",
        ])
        openHikeDetail(in: app)
        XCTAssertTrue(scrollIntoView(element("hike-photo-strip", in: app), in: app))
        photoTile(at: 1, of: 2, in: app).tap()
        XCTAssertTrue(app.navigationBars["1 of 2"].waitForExistence(timeout: UITestTimeout.navigation))
        return app
    }
}
