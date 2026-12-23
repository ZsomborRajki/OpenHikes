//
//  CommunityUITests.swift
//  OpenHikesUITests
//
//  The Community tab as a hiker uses it: finding a hike, opening it, keeping
//  it, blocking its author and sharing one.
//
//  A launch running tests has no community transport, so no picker, list,
//  preview or share button. `--ui-test-community=<scenario>` is the way past,
//  and selects ``SeededCommunityTransport``.
//
//  Every scenario starts the map over the fixture trailhead, where the seeded
//  hikes are: a browse with no region sits on a spinner. See
//  `launchCommunity(scenario:extraArguments:)`.
//

import CoreLocation
import XCTest

nonisolated final class CommunityUITests: XCTestCase {
    // MARK: - Finding the list

    /// The picker is drawn only when the launch has a transport, and selecting
    /// its Community half asks the database something.
    @MainActor
    func testCommunityTabListsPublishedHikes() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)

        for title in SeededHike.allTitles {
            XCTAssertTrue(
                communityRow(titled: title, in: app)
                    .waitForExistence(timeout: UITestTimeout.existence),
                "\"\(title)\" should be listed once the Community tab is selected"
            )
        }
    }

    /// A launch that does not ask for a stand-in database cannot reach a shared
    /// one by any gesture.
    @MainActor
    func testCommunityIsAbsentWithoutASeededDatabase() {
        let app = launchApp(arguments: ["--ui-test-expanded-sheet"])

        // The heading first: it stands where the picker would, so once it is
        // drawn the segment's absence is a fact and not a slow launch.
        XCTAssertTrue(
            app.staticTexts["Hikes"].waitForExistence(timeout: UITestTimeout.existence),
            "a launch with no transport shows the old heading in the picker's place"
        )
        // The segment and not the picker's identifier: the picker's container
        // is not reliably in the tree even when it is drawn.
        XCTAssertFalse(
            app.buttons["Community"].exists,
            "an ordinary UI-test launch must not be able to select Community at all"
        )
    }

    @MainActor
    func testAnEmptyAreaSaysSoRatherThanShowingNothing() {
        let app = launchCommunity(scenario: .empty)
        selectCommunityTab(in: app)

        XCTAssertTrue(
            element("community-nearby-empty", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "an area with nothing published should say so"
        )
    }

    @MainActor
    func testAFailedSearchOffersTheRetry() {
        let app = launchCommunity(scenario: .failing)
        selectCommunityTab(in: app)

        let empty = element("community-nearby-empty", in: app)
        XCTAssertTrue(
            empty.waitForExistence(timeout: UITestTimeout.existence),
            "a failed search should report itself where the rows would be"
        )
        // Through `awaitCommunityAnswer`, because the retry exists only once a
        // search has been asked for: an idle browser draws a row where the
        // failure's would be, too.
        XCTAssertTrue(
            awaitCommunityAnswer(app.buttons["Try Again"], in: app),
            "a failure the hiker can do nothing about is a failure with a retry"
        )
    }

    // MARK: - Opening one

    /// Asserted on what the hiker keeps, because a button that changed its
    /// title proves nothing about what was saved. Importing replaces the path
    /// with the new hike's own screen: see ``MapSheet/openImported(_:from:)``.
    @MainActor
    func testImportingAPublishedHikeAddsItToTheLibrary() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)

        tapWhenReady(element("community-import-button", in: app))

        XCTAssertTrue(
            app.navigationBars[SeededHike.ridgeTitle]
                .waitForExistence(timeout: UITestTimeout.existence),
            "importing should open the hike it just saved"
        )
        XCTAssertTrue(
            photoTile(at: 1, of: SeededHike.ridgePhotoCount, in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the imported hike should carry the photographs that came with it"
        )

        // Backing out lands on the sheet with the Community tab still selected,
        // so the hiker's own list has to be asked for.
        popScreen(in: app)
        selectMyHikesTab(in: app)
        awaitHikeRow(titled: SeededHike.ridgeTitle, in: app)
    }

    /// The row of a hike already imported is still in the community list, and
    /// opens the hiker's own copy.
    ///
    /// Asserted on the share control, because the two screens carry the same
    /// title: the share button belongs to the hiker's own screen and the import
    /// button to the preview.
    @MainActor
    func testTappingAnImportedHikeOpensTheHikeRatherThanThePreview() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)
        tapWhenReady(element("community-import-button", in: app))
        XCTAssertTrue(
            element("community-share-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "importing should open the hike it just saved"
        )

        // Back to the list, which is still the community one.
        popScreen(in: app)
        let row = communityRow(titled: SeededHike.ridgeTitle, in: app)
        XCTAssertTrue(
            awaitCommunityAnswer(row, in: app),
            "the imported hike should still be listed among the published ones"
        )
        row.tap()

        XCTAssertTrue(
            element("community-share-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a hike already imported should open as the hiker's own"
        )
        XCTAssertFalse(
            element("community-import-button", in: app).exists,
            "and not as the page offering to add it again"
        )
    }

    /// The menu in the navigation bar is the second way to the import, for a
    /// hiker who decided from the row and not from the page.
    ///
    /// The lake, so this is an import with no photographs behind it.
    @MainActor
    func testImportingFromTheToolbarMenuAddsItToTheLibrary() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.lakeTitle, in: app)

        tapWhenReady(element("community-actions-menu", in: app))
        tapWhenReady(element("community-import-menu-button", in: app))

        XCTAssertTrue(
            element("community-share-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "importing from the menu should open the hike it just saved"
        )

        popScreen(in: app)
        selectMyHikesTab(in: app)
        awaitHikeRow(titled: SeededHike.lakeTitle, in: app)
    }

    /// A stranger's photograph opens full screen, and leaving it comes back to
    /// the preview. Its files belong to the preview underneath, which has to
    /// stay on the stack or they are collected out from under the gallery.
    @MainActor
    func testOpeningAPhotographFromThePreviewShowsItLarge() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)

        tapWhenReady(communityPhotoTile(at: 0, in: app))

        XCTAssertTrue(
            element("community-photo-viewer", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "tapping a photograph should open it full screen"
        )
        XCTAssertTrue(
            app.navigationBars["1 of \(SeededHike.ridgePhotoCount)"]
                .waitForExistence(timeout: UITestTimeout.existence),
            "the gallery should open on the photograph that was tapped"
        )

        swipeToPhoto(2, of: SeededHike.ridgePhotoCount, in: app)

        closePhotoGallery(in: app)

        XCTAssertTrue(
            communityPhotoStrip(in: app).waitForExistence(timeout: UITestTimeout.existence),
            "backing out of the gallery should land on the preview it was opened from"
        )
    }

    /// A preview opened again after backing out has its pictures. Each visit
    /// downloads into a directory of its own, so the first visit's cleanup
    /// cannot delete the second's.
    @MainActor
    func testReopeningTheSamePreviewKeepsItsPhotographs() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)

        for _ in 0..<2 {
            openCommunityHike(titled: SeededHike.ridgeTitle, in: app)
            XCTAssertTrue(
                communityPhotoStrip(in: app).waitForExistence(timeout: UITestTimeout.existence),
                "the preview should show the photographs it downloaded, reopened or not"
            )
            popScreen(in: app)
        }
    }

    // MARK: - Moderation

    /// Anna published two of the three seeded hikes, so blocking her takes two
    /// rows and leaves one: a list that emptied would look like a list that
    /// broke.
    @MainActor
    func testBlockingAnAuthorHidesEveryHikeTheyPublished() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        blockAuthor(ofHikeTitled: SeededHike.ridgeTitle, leaving: SeededHike.lakeTitle, in: app)

        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) {
                !communityRow(titled: SeededHike.ridgeTitle, in: app).exists
                    && !communityRow(titled: SeededHike.scrambleTitle, in: app).exists
            },
            "blocking an author should take every hike they published"
        )
        XCTAssertTrue(
            communityRow(titled: SeededHike.lakeTitle, in: app).exists,
            "blocking one author must not empty the list"
        )
    }

    // MARK: - Publishing

    /// The notes typed on the share form reach the hike. Asserted across a
    /// close and a reopen, because a value read straight back out of the field
    /// would prove only that the keyboard works. The fixture GPX has no
    /// description, so the box starts empty.
    @MainActor
    func testNotesTypedOnTheShareSheetStayWithTheHike() {
        let app = launchCommunity(
            scenario: .seeded,
            extraArguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        let notes = "Boggy after the second bridge. Good bench at the top."

        tapWhenReady(element("community-share-button", in: app))
        let field = element("community-share-notes", in: app)
        XCTAssertTrue(
            field.waitForExistence(timeout: UITestTimeout.existence),
            "the share sheet should ask for notes"
        )
        field.tap()
        field.typeText(notes)
        // Cancelled and not shared: the notes belong to the walk, whether or
        // not it is published.
        app.buttons["community-send-dismiss"].tap()

        tapWhenReady(element("community-share-button", in: app))
        let reopened = element("community-share-notes", in: app)
        XCTAssertTrue(
            reopened.waitForExistence(timeout: UITestTimeout.existence),
            "the share sheet should have come back"
        )
        XCTAssertEqual(
            reopened.value as? String,
            notes,
            "what was typed should have landed on the hike rather than on the sheet"
        )
    }

    /// A hike waiting for review can be asked for back. Shared first and not
    /// seeded, because the share is what puts a hike in that state.
    @MainActor
    func testAWaitingHikeCanAskToBeWithdrawn() {
        let app = shareTheImportedHike(scenario: .seeded)

        tapWhenReady(element("community-share-button", in: app))
        tapWhenReady(element("community-withdraw-button", in: app))
        XCTAssertTrue(
            element("community-withdrawal-note", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a hike waiting for review should offer a way to ask for it back"
        )
        // The record names are on the `Hike` row and nowhere else, so this
        // screen is the last place to read them.
        tapWhenReady(element("community-withdrawal-send", in: app))
        let message = element("community-withdrawal-fallback-text", in: app)
        XCTAssertTrue(message.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertTrue(
            (message.label + (message.value as? String ?? ""))
                .contains("CommunityHikeSubmission:"),
            "the request has to name the submission a reviewer would delete"
        )
    }

    /// Nothing tells this device that its submission is gone, so a declined
    /// hike goes on reading *waiting for review*. The way back: ask, be told,
    /// reset, share.
    @MainActor
    func testAWaitingHikeWhoseSubmissionIsGoneCanBeSharedAgain() {
        let app = shareTheImportedHike(scenario: .declined)

        tapWhenReady(element("community-share-button", in: app))
        tapWhenReady(element("community-waiting-check-button", in: app))
        XCTAssertTrue(
            app.alerts["No longer waiting for review"].waitForExistence(timeout: UITestTimeout.existence),
            "a hike whose submission is gone should say so, and never why"
        )
        tapWhenReady(element("community-liveness-reset-button", in: app))

        tapWhenReady(element("community-share-button", in: app))
        XCTAssertTrue(
            element("community-author-field", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a reset hike should open the share form again"
        )
    }
}
