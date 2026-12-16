//
//  PlaceUITests+Photos.swift
//  OpenHikesUITests
//
//  A place's photographs. The gallery they open in pages through the whole
//  hike's, so a hiker can be sent to the map from a photograph taken
//  somewhere else, over a place whose screen pins only its own.
//

import XCTest

extension PlaceUITests {
    @MainActor
    func testAPhotoTakenElsewhereOpensItsPinFromAPlace() {
        let app = launchApp(arguments: [
            "--ui-test-import-gpx=\(PlaceFixture.gpxName)",
            "--ui-test-seed-photos=2",
            "--ui-test-seed-place-photos=1",
        ])
        openHikeDetail(in: app, titled: PlaceFixture.hikeTitle)
        openPlace(named: PlaceFixture.ownPlace, in: app)
        let tile = photoTile(at: 1, of: 1, in: app)
        scrollToTap(tile, in: app)
        XCTAssertTrue(
            app.navigationBars["1 of 2"].waitForExistence(timeout: UITestTimeout.navigation),
            "a place's photograph opens among the whole hike's"
        )

        swipeToPhoto(2, of: 2, in: app)
        tapWhenReady(element("photo-show-on-map-button", in: app))
        awaitClosedPhotoGallery(in: app)

        XCTAssertTrue(
            element("photo-pin-preview", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "Show on Map should open the photograph's pin, though it is not the place's"
        )
        XCTAssertTrue(element("hike-place-title", in: app).exists, "over the place it was asked from")
    }
}
