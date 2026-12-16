//
//  PhotoUITests+DetailReturn.swift
//  OpenHikesUITests
//
//  A photograph is opened over the hike's screen and closed back onto it, and
//  nothing underneath has moved: the sheet is at the height the hiker had it,
//  with the strip where they left it.
//

import XCTest

extension PhotoUITests {
    @MainActor
    func testReturningFromAPhotoKeepsHikeDetailWorking() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-photos=2",
        ])
        openHikeDetail(in: app)

        for index in 1...2 {
            let strip = element("hike-photo-strip", in: app)
            XCTAssertTrue(scrollIntoView(strip, in: app))
            let sheet = element("map-sheet", in: app)
            let place = (sheet: sheet.frame, strip: strip.frame)
            photoTile(at: index, of: 2, in: app).tap()
            XCTAssertTrue(element("photo-viewer", in: app).waitForExistence(timeout: UITestTimeout.navigation))
            closePhotoGallery(in: app)
            XCTAssertTrue(
                app.navigationBars[UITestFixture.importedHikeTitle]
                    .waitForExistence(timeout: UITestTimeout.navigation)
            )
            XCTAssertTrue(strip.waitForExistence(timeout: UITestTimeout.navigation))
            XCTAssertEqual(sheet.frame, place.sheet, "the sheet should not have moved under the photo")
            XCTAssertEqual(strip.frame, place.strip, "nor the hike's screen have scrolled")
        }
    }
}
