//
//  OrientationUITests+CommonsGallery.swift
//  OpenHikesUITests
//
//  The gallery a Wikimedia Commons photograph's screen opens, turned over
//  while it is up, and where its credit stands once it has been.
//
//  A rotation moves the sheet's screens to the side panel, a different host,
//  and a gallery either of them presented went down with it: the hiker turned
//  the phone to see a picture bigger and was dropped back on the screen they
//  had opened it from. It is in a window of its own now, which a rotation
//  turns and nothing else.
//
//  Split out of `OrientationUITests` for the reason `+Gallery` is.
//

import XCTest

extension OrientationUITests {
    /// Opened in portrait, paged once, turned both ways: still up, still on
    /// the page it was left at, and still answering its buttons.
    @MainActor
    func testACommonsGalleryStaysOpenThroughARotation() {
        addTeardownBlock {
            await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        }
        XCUIDevice.shared.orientation = .portrait
        let app = launchCommunity(scenario: .commons)
        XCTAssertTrue(waitForPortrait(app), "the app should have started upright")
        selectCommunityTab(in: app)
        let pin = communityCommonsPhotoPin(in: app)
        XCTAssertTrue(
            pin.waitForExistence(timeout: UITestTimeout.trace),
            "precondition: the tab's search should put the area's photographs on the map"
        )
        pin.tap()
        tapWhenReady(element("commons-photo-header", in: app))
        let gallery = element("community-photo-viewer", in: app)
        XCTAssertTrue(
            gallery.waitForExistence(timeout: UITestTimeout.navigation),
            "precondition: the photograph should open its gallery"
        )
        gallery.swipeLeft()
        let secondPage = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "2 of "))
            .firstMatch
        XCTAssertTrue(secondPage.waitForExistence(timeout: UITestTimeout.navigation))

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForLandscape(app))
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                gallery.exists && gallery.frame.width > app.frame.width * Self.minimumFilledWindowShare
            },
            "turned to landscape, the gallery should stay up and take the window"
        )
        XCTAssertTrue(secondPage.exists, "on the page it was left at")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitForPortrait(app))
        XCTAssertTrue(
            secondPage.waitForExistence(timeout: UITestTimeout.navigation),
            "turned back upright, the gallery should still be on that page"
        )
        gallery.swipeLeft()
        XCTAssertTrue(
            app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "3 of ")).firstMatch
                .waitForExistence(timeout: UITestTimeout.navigation),
            "and go on paging"
        )
    }

    /// Opened in landscape, the credit is along the foot of the window as it
    /// is upright, and a tap takes it off the photograph the hiker turned the
    /// phone to see.
    @MainActor
    func testALandscapeGalleryCreditsAtTheFootUntilATapClearsIt() {
        addTeardownBlock {
            await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        }
        XCUIDevice.shared.orientation = .portrait
        let app = launchCommunity(scenario: .commons)
        XCTAssertTrue(waitForPortrait(app), "the app should have started upright")
        selectCommunityTab(in: app)
        // Tapped upright: the pins stand across the middle of the map above
        // the sheet, and in landscape the panel is over the leading third of it.
        let pin = communityCommonsPhotoPin(in: app)
        XCTAssertTrue(pin.waitForExistence(timeout: UITestTimeout.trace))
        pin.tap()
        let header = element("commons-photo-header", in: app)
        XCTAssertTrue(header.waitForExistence(timeout: UITestTimeout.navigation))

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForLandscape(app))
        tapWhenReady(header)
        let gallery = element("community-photo-viewer", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                gallery.exists && gallery.frame.width > app.frame.width * Self.minimumFilledWindowShare
            },
            "precondition: the gallery should take the window"
        )

        let credit = element("photo-source-link", in: app)
        XCTAssertTrue(credit.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertEqual(credit.value as? String, "Photo by \(SeededCommons.firstAuthor)")
        XCTAssertGreaterThan(credit.frame.minY, app.frame.height * Self.footShare, "the credit is along the foot")
        XCTAssertLessThanOrEqual(credit.frame.maxY, app.frame.maxY, "and all of it is on screen")

        gallery.tap()
        XCTAssertTrue(
            credit.waitForNonExistence(timeout: UITestTimeout.navigation),
            "a tap should leave the photograph alone on the screen"
        )
        gallery.tap()
        XCTAssertTrue(credit.waitForExistence(timeout: UITestTimeout.navigation))
    }

    /// How far down a landscape window its foot begins.
    private static let footShare: CGFloat = 0.7
}
