//
//  CommunityPublishedPhotosUITests.swift
//  OpenHikesUITests
//
//  What a hike that is already live offers when its author comes back to it.
//
//  This is the one state in the app that could publish a duplicate, and it
//  could do it in a single tap. A published hike's menu led with *Share
//  Again*; a submission cannot be amended, so that made a second listing of
//  the same walk and pointed this device at it, leaving the first live,
//  findable and invisible to the person who made it. The hiker's actual errand
//  — the photographs they got off the camera after the walk went up — had
//  nowhere to go at all.
//
//  So the assertion is in two halves, and the negative one is the point:
//  *Add Photos to This Trail* is there, and nothing is beside it but the two
//  items about the listing itself, whatever a fourth might be called. A unit test
//  can pin where a contribution is aimed, and does — see
//  ``CommunityOwnListingPhotosTests``. Only a launch can say what the menu on
//  a live hike puts under the hiker's thumb.
//
//  The scenario is ``SeededCommunityScenario/published``, which is the only
//  way automation reaches that state: ``CommunityPublicationCheck`` writes
//  ``Hike/communityListingID`` from `publication(of:)`'s answer, and nothing
//  else does.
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
        let app = shareTheImportedHike()

        // Back out and in again, which is what asks the publication check a
        // second time: it runs from a `.task(id: hike.id)` on the share
        // button, and the id does not change when a submission is written, so
        // its first run was against a hike that had none. Re-entering is also
        // what a hiker does.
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

    /// Imports the bundled GPX, shares it, and leaves the hike's own screen on
    /// top with a submission against it.
    ///
    /// The same four taps of setup ``AccessibilityUITests`` makes for the
    /// withdrawal form, and made again here rather than shared: that copy is
    /// private to an audit class whose launches carry different arguments, and
    /// a helper reached across two classes to save four lines is how one
    /// class's scenario quietly becomes another's.
    @MainActor
    private func shareTheImportedHike(
        scenario: SeededCommunityScenario = .published,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = launchCommunity(
            scenario: scenario,
            extraArguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"] + extraArguments
        )
        openHikeDetail(in: app)

        tapWhenReady(element("community-share-button", in: app))
        element("community-author-field", in: app).tap()
        element("community-author-field", in: app).typeText("Ada")
        tapWhenReady(element("community-share-confirm", in: app))
        XCTAssertTrue(
            element("community-share-sent", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the menu this class is about needs a submission to be about"
        )
        app.buttons["community-send-dismiss"].tap()
        return app
    }

    /// The other half of dropping *Share Again*: a takedown has to be
    /// survivable.
    ///
    /// Nothing tells this device when a reviewer removes a listing, so a
    /// published hike goes on reading published — and since it is published it
    /// offers no share form, aims its photographs at a listing that is gone,
    /// and is refused as a retread if the walk is recorded again. Every way
    /// out is shut. This walks the way back in: ask, be told, reset, share.
    ///
    /// ``SeededCommunityScenario/takenDown`` is what makes it reachable — one
    /// yes from `publication(of:)` so the device believes it is live, and
    /// `nil` afterwards. Believing it first is the point; a scenario that
    /// always said `nil` would never reach the published menu at all.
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

        // The assertion that matters is not the alert but what the hike can do
        // afterwards: the share form is the thing a published hike does not
        // have, so reaching it is proof the reset undid the publication rather
        // than only the badge.
        tapWhenReady(element("community-share-button", in: app))
        XCTAssertTrue(
            element("community-author-field", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a forgotten hike should be shareable again, which is the whole point of forgetting it"
        )
    }

    /// The way back has to say so when the store refuses it.
    ///
    /// ``CommunityPublicationCheckTests`` pins the model's half: a refused save
    /// puts both record names back and leaves unrelated edits alone. What only
    /// a launch can show is that the tap *tells* the hiker — a reset that was
    /// refused and said nothing looks exactly like one that was never pressed —
    /// and that the hike afterwards still is what its menu says it is, rather
    /// than reading unshared on screen while the store still holds both names.
    ///
    /// A disk that fails on request is not something automation can ask for,
    /// so `--ui-test-refuse-publication-reset` makes the save throw.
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

        // Reaching the published menu again is the assertion: a hike whose
        // reset had gone through is shareable, and its button opens the form.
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
