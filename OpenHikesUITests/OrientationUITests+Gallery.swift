//
//  OrientationUITests+Gallery.swift
//  OpenHikesUITests
//
//  The hiker's own gallery in landscape: where its pages come to rest, and that
//  *Show on Map* leaves the map in view beside the panel.
//

import XCTest

extension OrientationUITests {
    /// How far a settled page's middle may sit from the window's: rounding.
    private static let centeringTolerance: CGFloat = 2

    /// Every page of a landscape gallery comes to rest in the middle of the
    /// window.
    ///
    /// In landscape the pager spans the window with the safe-area insets as
    /// content insets, where a paging that steps by anything but the pages'
    /// width drifts further with every swipe. The clamp at the end puts the
    /// last page back, so the page asserted is a middle one.
    @MainActor
    func testLandscapeGalleryPagesStayCentered() {
        let app = launchUpright(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-photos=4",
        ])
        openFirstPhoto(of: 4, in: app)
        turn(app, to: .landscapeLeft)

        let pager = app.scrollViews["photo-viewer"]
        XCTAssertTrue(pager.waitForExistence(timeout: UITestTimeout.navigation))
        for page in 2...3 {
            pager.swipeLeft()
            XCTAssertTrue(app.navigationBars["\(page) of 4"].waitForExistence(timeout: UITestTimeout.navigation))
        }
        // The picture on screen is the one the window's middle falls in.
        let pictures = pager.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Photo taken"))
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                pictures.allElementsBoundByIndex.contains { picture in
                    let frame = picture.frame
                    return frame.minX < app.frame.midX && frame.maxX > app.frame.midX
                        && abs(frame.midX - app.frame.midX) <= Self.centeringTolerance
                }
            },
            "the third page should rest in the middle of the window"
        )
    }

    /// *Show on map* in landscape closes the gallery on the map and the panel
    /// beside it, with the photograph's pin open in the map's half.
    @MainActor
    func testLandscapeShowOnMapOpensThePinBesideThePanel() {
        let app = launchUpright(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-seed-photos=2",
        ])
        openFirstPhoto(of: 2, in: app)
        turn(app, to: .landscapeLeft)

        element("photo-show-on-map-button", in: app).tap()
        awaitClosedPhotoGallery(in: app)
        let panel = element("map-side-panel", in: app)
        XCTAssertTrue(
            panel.waitForExistence(timeout: UITestTimeout.navigation),
            "the hike should be in the panel the turned phone gets"
        )
        XCTAssertTrue(app.navigationBars[UITestFixture.importedHikeTitle].exists)
        let preview = element("photo-pin-preview", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                preview.exists && preview.frame.minX >= panel.frame.maxX && app.frame.contains(preview.frame)
            },
            "the photo's pin should be open on the map, clear of the panel"
        )
    }
}
