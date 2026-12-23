//
//  CommunityPhotoPinUITests.swift
//  OpenHikesUITests
//
//  From a stranger's gallery to its pin on the map, and back into the gallery
//  from the pin.
//

import XCTest

nonisolated final class CommunityPhotoPinUITests: XCTestCase {
    /// The preview inside the callout exists only while the callout is open, so
    /// finding it is finding a pin that opened itself.
    @MainActor
    func testShowOnMapOpensThePinAndItsPictureReopensTheGallery() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)

        tapWhenReady(communityPhotoTile(at: 0, in: app))
        let viewer = element("community-photo-viewer", in: app)
        XCTAssertTrue(
            viewer.waitForExistence(timeout: UITestTimeout.existence),
            "tapping a photograph should open the gallery"
        )

        let showOnMap = element("community-photo-show-on-map-button", in: app)
        XCTAssertTrue(
            showOnMap.waitForExistence(timeout: UITestTimeout.existence),
            "an anchored photograph should offer to show where it was taken"
        )
        showOnMap.tap()
        awaitClosedPhotoGallery(in: app)

        // Waited for together with its position: the sheet is still settling to
        // its middle detent while the camera moves, so a frame read as the
        // preview appears is one read in the middle of an animation. Above the
        // sheet, or the tap below would land on the sheet.
        let sheet = element("map-sheet", in: app)
        let preview = element("community-photo-pin-preview", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                preview.exists && sheet.exists && preview.frame.maxY < sheet.frame.minY
            },
            "showing a photograph on the map should open that pin's callout, clear of the sheet"
        )

        preview.tap()
        XCTAssertTrue(
            viewer.waitForExistence(timeout: UITestTimeout.navigation),
            "tapping a pin's picture should open the gallery at that photograph"
        )
        XCTAssertTrue(
            app.navigationBars["1 of \(SeededHike.ridgePhotoCount)"]
                .waitForExistence(timeout: UITestTimeout.existence),
            "the gallery should reopen on the photograph whose pin was tapped"
        )

        closePhotoGallery(in: app)
        XCTAssertTrue(preview.exists, "and Back should come back to that pin, still open")
    }

    /// A block decided in the gallery changes which photographs the hiker may
    /// see while the hike's screen is still up, so nothing but the block itself
    /// tells the map.
    @MainActor
    func testBlockingAContributorTakesTheirPhotoOffTheMap() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.lakeTitle, in: app)
        tapWhenReady(communityPhotoTile(at: 0, in: app))
        tapWhenReady(element("community-photo-show-on-map-button", in: app))
        awaitClosedPhotoGallery(in: app)
        let preview = element("community-photo-pin-preview", in: app)
        XCTAssertTrue(
            preview.waitForExistence(timeout: UITestTimeout.navigation),
            "precondition: the contributed photograph's pin is open"
        )

        tapWhenReady(preview)
        tapWhenReady(element("community-photo-actions", in: app))
        tapWhenReady(element("community-photo-block", in: app))
        tapWhenReady(element("community-photo-block-confirm", in: app).firstMatch)
        awaitClosedPhotoGallery(in: app)

        XCTAssertTrue(
            communityPhotoTile(at: 0, in: app).waitForNonExistence(timeout: UITestTimeout.navigation),
            "precondition: the strip hides a blocked contributor's photographs"
        )
        XCTAssertTrue(
            preview.waitForNonExistence(timeout: UITestTimeout.navigation),
            "and so should the map, the open pin included"
        )
    }
}
