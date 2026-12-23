//
//  CommunityPublishedPhotosUITests.swift
//  OpenHikesUITests
//
//  What a hike that is already live offers its author.
//
//  A submission cannot be amended, so sharing a published hike again would make
//  a second listing and leave the first live and forgotten. The menu therefore
//  offers *Add Photos to This Trail* and the two items about the listing
//  itself, and nothing else. ``CommunityOwnListingPhotosTests`` pins where the
//  photographs are sent.
//

import XCTest

nonisolated final class CommunityPublishedPhotosUITests: XCTestCase {
    /// The menu of a hike shared once, with no photographs sent after it.
    private static let publishedMenuItems = [
        "community-add-photos-button",
        "community-liveness-button",
        "community-withdraw-button",
    ]

    /// The menu on a live hike, and the form behind its first item.
    @MainActor
    func testAPublishedHikeOffersPhotographsRatherThanASecondCopy() {
        let app = shareTheImportedHike(scenario: .published)

        // Out and in again: the check that finds the hike published runs from a
        // `.task(id: hike.id)`, and a submission does not change the id, so its
        // first run was before there was one.
        popScreen(in: app)
        openHikeDetail(in: app)

        tapWhenReady(element("community-share-button", in: app))
        let addPhotos = element("community-add-photos-button", in: app)
        XCTAssertTrue(
            addPhotos.waitForExistence(timeout: UITestTimeout.existence),
            "a published hike should offer to add photographs to the trail it already is"
        )
        // Everything the menu holds, so that a second copy offered under any
        // name is one item too many.
        let offered = app.collectionViews
            .containing(.any, identifier: "community-add-photos-button")
            .firstMatch
            .buttons
            .allElementsBoundByIndex
        XCTAssertEqual(
            offered.map(\.identifier),
            Self.publishedMenuItems,
            """
            and nothing but the check that it is still live, without which a hike \
            taken down could never be shared again, and the way to ask for its \
            removal: \(offered.map(\.label))
            """
        )

        tapWhenReady(addPhotos)
        XCTAssertTrue(
            element("community-photos-target", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the form should name the trail the photographs are going on"
        )
        XCTAssertTrue(
            element("community-photos-reason", in: app).exists,
            """
            and say why the walk itself is staying put — a published hike has no \
            refusal behind it, so this is the one target whose footer comes from \
            somewhere else
            """
        )
    }

    /// A takedown is survivable. Nothing tells this device when a reviewer
    /// removes a listing, so the hike goes on reading published, with no share
    /// form and its photographs aimed at a listing that is gone. This walks the
    /// way back: ask, be told, reset, share.
    ///
    /// ``SeededCommunityScenario/takenDown`` says yes once, because the hike
    /// has to be believed live to reach the published menu.
    @MainActor
    func testAHikeWhoseListingIsGoneCanBeSharedAgain() {
        let app = shareTheImportedHike(scenario: .takenDown)
        popScreen(in: app)
        openHikeDetail(in: app)

        tapWhenReady(element("community-share-button", in: app))
        let check = element("community-liveness-button", in: app)
        XCTAssertTrue(
            check.waitForExistence(timeout: UITestTimeout.existence),
            "a live hike should offer to check whether it is still live"
        )
        tapWhenReady(check)

        let reset = element("community-liveness-reset-button", in: app)
        XCTAssertTrue(
            reset.waitForExistence(timeout: UITestTimeout.existence),
            "a hike whose listing has gone should say so and offer the way back"
        )
        tapWhenReady(reset)

        // A published hike has no share form, so reaching it shows that the
        // reset undid the publication and not only the badge.
        tapWhenReady(element("community-share-button", in: app))
        XCTAssertTrue(
            element("community-author-field", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a forgotten hike should be shareable again, which is the whole point of forgetting it"
        )
    }

    /// A reset the store refuses is told, or it would look like one that was
    /// never pressed, and the hike goes on being what its menu says it is.
    ///
    /// `--ui-test-refuse-publication-reset` makes the save throw.
    @MainActor
    func testARefusedResetIsToldAndLeavesTheHikePublished() {
        let app = shareTheImportedHike(
            scenario: .takenDown,
            extraArguments: ["--ui-test-refuse-publication-reset"]
        )
        popScreen(in: app)
        openHikeDetail(in: app)

        tapWhenReady(element("community-share-button", in: app))
        let check = element("community-liveness-button", in: app)
        XCTAssertTrue(
            check.waitForExistence(timeout: UITestTimeout.existence),
            "a live hike should offer to check whether it is still live"
        )
        tapWhenReady(check)
        tapWhenReady(element("community-liveness-reset-button", in: app))

        let refusal = app.alerts["Couldn’t reset"]
        XCTAssertTrue(
            refusal.waitForExistence(timeout: UITestTimeout.existence),
            "a reset the store refused should say so, not look as though it did nothing"
        )
        refusal.buttons["OK"].tap()
        XCTAssertTrue(waitUntil { !refusal.exists }, "OK should close the notice")

        // The published menu again: a hike whose reset had gone through would
        // open the form.
        tapWhenReady(element("community-share-button", in: app))
        XCTAssertTrue(
            element("community-liveness-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a hike whose reset was refused should still read as published"
        )
        XCTAssertFalse(
            element("community-author-field", in: app).exists,
            "and must not offer the share form a forgotten hike would"
        )
    }
}
