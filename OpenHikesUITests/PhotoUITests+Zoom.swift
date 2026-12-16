//
//  PhotoUITests+Zoom.swift
//  OpenHikesUITests
//
//  What a finger does to a full-screen photograph: a double tap goes into it
//  and out again, a drag moves about one that is zoomed and puts away one that
//  is not, and a tap clears the bars off it.
//

import XCTest

extension PhotoUITests {
    /// Zoom is not something XCUITest can read off a picture, so it is read
    /// off what a drag down does. The same drag, twice: over a zoomed
    /// photograph it moves the picture, and over a whole one it closes the
    /// gallery.
    @MainActor
    func testADragMovesAZoomedPhotoAndPutsAWholeOneAway() {
        let app = openSeededGallery(of: 2)
        let gallery = photoGallery(in: app)

        gallery.doubleTap()
        gallery.swipeDown()
        // Out again, which a gallery the drag had closed could not answer.
        gallery.doubleTap()
        XCTAssertTrue(
            app.navigationBars["1 of 2"].exists,
            "a drag over a zoomed photograph should move about in it"
        )

        gallery.swipeDown()
        awaitClosedPhotoGallery(in: app)
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle].waitForExistence(timeout: UITestTimeout.navigation),
            "a drag over a whole photograph should put it away, back on the hike"
        )
    }

    @MainActor
    func testATapClearsTheBarsOffThePhoto() {
        let app = openSeededGallery(of: 2)
        let gallery = photoGallery(in: app)
        let bar = app.navigationBars["1 of 2"]
        let credit = element("photo-credit", in: app)
        XCTAssertTrue(credit.exists, "the foot of the photograph should say when it was taken")

        gallery.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: UITestTimeout.navigation), "a tap should clear the bar away")
        XCTAssertTrue(credit.waitForNonExistence(timeout: UITestTimeout.navigation), "and the caption with it")

        gallery.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: UITestTimeout.navigation), "and another tap bring them back")
        XCTAssertTrue(credit.waitForExistence(timeout: UITestTimeout.navigation))
    }

    @MainActor
    private func openSeededGallery(of count: Int) -> XCUIApplication {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-photos=\(count)",
        ])
        openHikeDetail(in: app)
        XCTAssertTrue(scrollIntoView(element("hike-photo-strip", in: app), in: app))
        photoTile(at: 1, of: count, in: app).tap()
        XCTAssertTrue(app.navigationBars["1 of \(count)"].waitForExistence(timeout: UITestTimeout.navigation))
        return app
    }
}
