//
//  CommunityPhotoUITests.swift
//  OpenHikesUITests
//
//  Photographs somebody added to a trail they did not publish: on a published
//  hike whose author shared none, and on an OpenStreetMap route.
//
//  They sit on a screen headed with somebody else's name, so the credit in the
//  bar along a photograph's foot is all that says whose they are. How they are
//  numbered after an author's own is ``CommunityContributedGalleryTests``'.

import XCTest

nonisolated final class CommunityPhotoUITests: XCTestCase {
    // MARK: - A trail that had none

    @MainActor
    func testAPublishedHikeShowsPhotographsSomebodyElseAdded() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.lakeTitle, in: app)

        XCTAssertTrue(
            communityPhotoStrip(in: app).waitForExistence(timeout: UITestTimeout.trace),
            "a hike with contributed photographs should draw a strip for them"
        )
        for index in 0..<SeededContribution.photoCount {
            XCTAssertTrue(
                communityPhotoTile(at: index, in: app)
                    .waitForExistence(timeout: UITestTimeout.existence),
                "contributed photograph \(index + 1) should be in the strip"
            )
        }
    }

    /// An OpenStreetMap route has no record in the public database, so what a
    /// contribution points at is an identity and not a record.
    @MainActor
    func testAnOpenStreetMapRouteShowsPhotographsSomebodyAdded() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededCuratedTrail.loopTitle, in: app)

        XCTAssertTrue(
            communityPhotoStrip(in: app).waitForExistence(timeout: UITestTimeout.trace),
            "an OpenStreetMap route with contributed photographs should draw a strip"
        )
        XCTAssertTrue(
            communityPhotoTile(at: 0, in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the first contributed photograph should be in the strip"
        )
    }

    // MARK: - Whose photograph it is

    @MainActor
    func testAContributedPhotographIsCreditedToWhoeverAddedIt() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.lakeTitle, in: app)

        tapWhenReady(communityPhotoTile(at: 0, in: app))

        XCTAssertTrue(
            element("community-photo-viewer", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "tapping a contributed photograph should open it large"
        )
        XCTAssertTrue(
            app.navigationBars["1 of \(SeededContribution.photoCount)"]
                .waitForExistence(timeout: UITestTimeout.existence)
        )
        XCTAssertEqual(
            element("photo-credit", in: app).label,
            "Photo by \(SeededContribution.author)",
            "the gallery should say who added the photograph it is showing"
        )
    }

    // MARK: - Guideline 1.2, on the photograph

    /// Guideline 1.2's two halves follow the photograph and not the hike. The
    /// menu names the contributor: blocking the trail's author would hide
    /// nothing about somebody else's photograph on it.
    @MainActor
    func testAContributedPhotographCanBeReportedAndItsAuthorBlocked() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.lakeTitle, in: app)

        tapWhenReady(communityPhotoTile(at: 0, in: app))
        tapWhenReady(element("community-photo-actions", in: app))

        XCTAssertTrue(
            element("community-photo-report", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a contributed photograph should be reportable"
        )
        let block = element("community-photo-block", in: app)
        XCTAssertTrue(
            block.waitForExistence(timeout: UITestTimeout.existence),
            "a contributed photograph's author should be blockable"
        )
        XCTAssertTrue(
            block.label.contains(SeededContribution.author),
            """
            the block item should name whoever added the photograph, not \
            whoever published the hike — it read "\(block.label)"
            """
        )
    }

    /// The hike author's own photographs get no such menu. The hike's screen
    /// offers both actions already, and two ways to them that name different
    /// records would be a bug.
    @MainActor
    func testTheHikeAuthorsOwnPhotographHasNoPerPhotoMenu() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        // The ridge's two are its author's own, and it has no contributions.
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)

        tapWhenReady(communityPhotoTile(at: 0, in: app))

        XCTAssertTrue(
            element("community-photo-viewer", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the gallery should open"
        )
        XCTAssertFalse(
            element("community-photo-actions", in: app)
                .waitForExistence(timeout: UITestTimeout.brief),
            "the hike author's own photograph should carry no per-photo menu"
        )
    }

    // MARK: - A takedown that half failed

    /// The photographs are off the hike and the copy behind them is not
    /// deleted, which the menu of the page still open can do.
    @MainActor
    func testAHalfFailedTakedownIsFinishedFromThePageItLeftOpen() {
        let app = launchCommunity(scenario: .reviewingCutShort)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.lakeTitle, in: app)
        tapWhenReady(communityPhotoTile(at: 0, in: app))

        takeThePhotographsDown(in: app)
        let notice = app.alerts["Taken down, but not deleted"]
        XCTAssertTrue(
            notice.waitForExistence(timeout: UITestTimeout.existence),
            "a takedown that left a copy behind should say so"
        )
        notice.buttons["OK"].tap()
        XCTAssertTrue(waitUntil { !notice.exists }, "OK should close the notice")
        XCTAssertTrue(
            app.navigationBars["1 of \(SeededContribution.photoCount)"].exists,
            "and leave the photograph it is about on screen"
        )
        XCTAssertFalse(
            element("community-photo-show-on-map-button", in: app).isEnabled,
            "whose pin has left the map"
        )

        takeThePhotographsDown(in: app)
        awaitClosedPhotoGallery(in: app)
        XCTAssertTrue(
            communityPhotoTile(at: 0, in: app).waitForNonExistence(timeout: UITestTimeout.navigation),
            "the hike should be left without the photographs"
        )
    }

    /// The page and the hike are left before it is finished, so the
    /// *Community* list has to offer it.
    @MainActor
    func testAHalfFailedTakedownIsFinishedFromTheCommunityList() {
        let app = launchCommunity(scenario: .reviewingCutShort)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.lakeTitle, in: app)
        tapWhenReady(communityPhotoTile(at: 0, in: app))

        takeThePhotographsDown(in: app)
        let notice = app.alerts["Taken down, but not deleted"]
        tapWhenReady(notice.buttons["OK"])
        XCTAssertTrue(waitUntil { !notice.exists }, "OK should close the notice")
        closePhotoGallery(in: app)
        popScreen(in: app)

        let finish = element("community-review-finish-takedown", in: app)
        XCTAssertTrue(scrollUntilVisible(finish, in: app), "the list should say what is left to delete")
        finish.tap()
        XCTAssertTrue(
            finish.waitForNonExistence(timeout: UITestTimeout.existence),
            "a takedown that is finished should leave the list"
        )
    }

    @MainActor
    private func takeThePhotographsDown(in app: XCUIApplication) {
        tapWhenReady(element("community-photo-actions", in: app))
        tapWhenReady(element("community-photo-take-down", in: app))
        tapWhenReady(element("community-photo-take-down-confirm", in: app))
    }
}
