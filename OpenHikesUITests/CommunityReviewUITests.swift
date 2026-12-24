//
//  CommunityReviewUITests.swift
//  OpenHikesUITests
//
//  The reviewer's half of the Community tab.
//
//  In production the review section is absent because the server refuses the
//  queue read, and no launch argument can stand in for that:
//  `--ui-test-community=reviewing` only pretends to be in the role. So these
//  are tests of the screens, not of the permission, which is
//  `CommunitySchema`'s.

import XCTest

nonisolated final class CommunityReviewUITests: XCTestCase {
    /// The queue stands above the published list, and the two are separate
    /// lists.
    @MainActor
    func testTheReviewSectionListsWhatIsWaiting() {
        let app = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: app)

        for title in SeededQueuedHike.allTitles {
            XCTAssertTrue(
                communityRow(titled: title, in: app)
                    .waitForExistence(timeout: UITestTimeout.existence),
                "\"\(title)\" should be waiting in the review section"
            )
        }
        // Swept for, and not waited on: with the queue above it the first
        // published row is past the fold, and `List` does not build a row it
        // has not been scrolled to.
        XCTAssertTrue(
            awaitCommunityAnswer(
                communityRow(titled: SeededHike.ridgeTitle, in: app),
                in: app
            ),
            "the published hikes should still be listed under it"
        )
    }

    /// A launch whose queue is refused draws no section at all. Every scenario
    /// but the two that review refuses it, as the server does for an account
    /// outside the `reviewer` role.
    @MainActor
    func testAnOrdinaryLaunchHasNoReviewSection() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)

        XCTAssertTrue(
            communityRow(titled: SeededHike.ridgeTitle, in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the published list should have drawn before the absence below means anything"
        )
        XCTAssertFalse(
            element("community-review-section", in: app).exists,
            "a hiker whose queue was refused should see no review section"
        )
        for title in SeededQueuedHike.allTitles {
            XCTAssertFalse(
                communityRow(titled: title, in: app).exists,
                "\"\(title)\" is queued, not published, and must not be listed"
            )
        }
    }

    /// The section is still there when the hiker comes back from their own
    /// hikes. The launch asks for the queue once, so leaving the tab has to
    /// keep its rows: see `CommunityReviewQueue.stopBrowsing()`.
    @MainActor
    func testTheReviewSectionSurvivesATripToMyHikes() {
        let app = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: app)
        let queued = communityRow(titled: SeededQueuedHike.title, in: app)
        XCTAssertTrue(
            queued.waitForExistence(timeout: UITestTimeout.existence),
            "the queue should have drawn before it can be left"
        )

        app.buttons["My Hikes"].tap()
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { !queued.exists },
            "the community list should have gone with the segment"
        )
        selectCommunityTab(in: app)

        XCTAssertTrue(
            queued.waitForExistence(timeout: UITestTimeout.existence),
            "and the review section should come back with it"
        )
        XCTAssertTrue(
            element("community-review-section", in: app).exists,
            "header included, not just the row"
        )
    }

    @MainActor
    func testOpeningAQueuedSubmissionShowsWhatIsBeingDecided() {
        let app = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: app)
        openQueuedSubmission(titled: SeededQueuedHike.photographedTitle, in: app)

        // `scrollUntilVisible`, because the photographs arrive after a download
        // and can appear above where a one-way search has scrolled to.
        XCTAssertTrue(
            scrollUntilVisible(reviewPhotoHeading(in: app), in: app),
            "the review screen should show the photographs it downloaded"
        )
        XCTAssertTrue(
            scrollUntilVisible(element("review-decline", in: app), in: app),
            "and offer the other decision beside publishing"
        )
    }

    /// Publishing takes the row away without asking the server again: see
    /// `CommunityReviewQueue.forget(_:)`.
    @MainActor
    func testPublishingTakesTheSubmissionOutOfTheQueue() {
        let app = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: app)
        openQueuedSubmission(titled: SeededQueuedHike.title, in: app)

        let publish = element("review-publish", in: app)
        XCTAssertTrue(
            scrollUntilVisible(publish, in: app),
            "the decision is at the foot of the screen, under what it is about"
        )
        // Enabled only once the submission has loaded, because the photo count
        // that goes onto the listing arrives with the photographs: see
        // `CommunityReviewDecisions.hasLoaded`.
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { publish.isEnabled },
            "publishing should wait for what is being decided about"
        )
        publish.tap()

        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) {
                !communityRow(titled: SeededQueuedHike.title, in: app).exists
            },
            "a published submission should leave the queue"
        )
        XCTAssertTrue(
            communityRow(titled: SeededQueuedHike.photographedTitle, in: app).exists,
            "and take nothing else with it"
        )
    }

    /// *Back* works while a publish is out, and a second review of the same
    /// submission would offer *Decline* over it. The seeded database never
    /// answers this publish.
    @MainActor
    func testASubmissionBeingPublishedCannotBeOpenedAgain() {
        let app = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: app)
        openQueuedSubmission(titled: SeededQueuedHike.photographedTitle, in: app)
        let publish = element("review-publish", in: app)
        XCTAssertTrue(scrollUntilVisible(publish, in: app), "precondition: the decision is reachable")
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { publish.isEnabled },
            "precondition: the submission has loaded"
        )
        publish.tap()
        popScreen(in: app)

        let row = communityRow(titled: SeededQueuedHike.photographedTitle, in: app)
        XCTAssertTrue(awaitCommunityAnswer(row, in: app), "the row stays until the answer comes")
        XCTAssertFalse(row.isEnabled, "and cannot be opened meanwhile")
        XCTAssertEqual(row.value as? String, "Sending", "which it says")

        // Tapped all the same. The next row can be opened only from the list,
        // so this one opened nothing.
        row.tap()
        openQueuedSubmission(titled: SeededQueuedHike.title, in: app)
        XCTAssertEqual(
            element("review-title-field", in: app).value as? String,
            SeededQueuedHike.title,
            "the other submission is still open to a decision"
        )
    }

    /// A published hike has no queue row, so what decides whether to offer the
    /// takedown is whether the server let this account read the queue:
    /// `CommunityReviewQueue.isReviewer`, a separate answer from an empty list.
    @MainActor
    func testTakeDownIsOfferedToAReviewerAndNobodyElse() {
        let reviewing = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: reviewing)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: reviewing)
        element("community-actions-menu", in: reviewing).tap()
        XCTAssertTrue(
            element("community-take-down-button", in: reviewing)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a reviewer should be able to unlist a published hike"
        )
        reviewing.terminate()

        let browsing = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: browsing)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: browsing)
        element("community-actions-menu", in: browsing).tap()
        XCTAssertTrue(
            element("community-report-button", in: browsing)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the menu should have opened before the absence below means anything"
        )
        XCTAssertFalse(
            element("community-take-down-button", in: browsing).exists,
            "an ordinary hiker must not be offered a control that can only fail"
        )
    }

    /// A reviewer can correct the title a hike is published under, and the one
    /// that was sent stays in front of them while they do. That only the
    /// listing takes the edited name is nothing a UI test can see.
    @MainActor
    func testAReviewerCanCorrectTheTitleBeforePublishing() {
        let app = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: app)
        openQueuedSubmission(titled: SeededQueuedHike.title, in: app)

        let field = element("review-title-field", in: app)
        XCTAssertTrue(
            scrollUntilVisible(field, in: app),
            "the title should be editable on the screen that decides about it"
        )
        field.tap()
        // A key at a time and not through the edit menu: a long press racing a
        // callout menu is a flake.
        field.typeText(
            String(repeating: XCUIKeyboardKey.delete.rawValue, count: SeededQueuedHike.title.count)
        )
        field.typeText("Karwendelhaus, by the north side")
        // The keyboard goes first, because it covers what the sheet has left at
        // its resting height: a swipe meant to scroll would start on it, and
        // *Publish* is in a `Form`, which builds a row only once something
        // scrolls to it.
        commitKeyboardEdit(in: app)

        XCTAssertTrue(
            element("review-original-title", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "what the hiker sent should still be readable beside the correction"
        )
        let publish = element("review-publish", in: app)
        XCTAssertTrue(scrollUntilVisible(publish, in: app), "the decision should still be reachable")
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { publish.isEnabled },
            "a titled submission should be publishable"
        )
    }

    /// One bad photograph costs that photograph and not the hike. The heading
    /// counts what is still going, and is what a test can read: the tiles are
    /// hidden from accessibility.
    @MainActor
    func testAReviewerCanLeaveOnePhotoOut() {
        let app = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: app)
        openQueuedSubmission(titled: SeededQueuedHike.photographedTitle, in: app)

        let heading = reviewPhotoHeading(in: app)
        XCTAssertTrue(
            scrollUntilVisible(heading, in: app),
            "the photographs should have arrived before any of them can be left out"
        )
        XCTAssertEqual(
            heading.label,
            "Photos (\(SeededQueuedHike.photoCount))",
            "the heading should start by counting them all"
        )

        element("review-photo-remove", in: app).firstMatch.tap()

        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) {
                heading.label == "Photos (\(SeededQueuedHike.photoCount - 1) of \(SeededQueuedHike.photoCount))"
            },
            "the heading should say how many are still going, and out of how many"
        )
        // Nothing has left the submission until Publish, so the tile is still
        // there to put back.
        element("review-photo-restore", in: app).firstMatch.tap()
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) {
                heading.label == "Photos (\(SeededQueuedHike.photoCount))"
            },
            "putting it back should restore the count"
        )
    }

    /// What the rotation test corrects the photographed submission's title to.
    private static let correctedTitle = "Steinerne Rinne, from the Wilder Kaiser hut"

    /// A turn of the phone mid-review keeps the review: a photograph struck off
    /// and a title corrected are both still there after it.
    ///
    /// The screen is drawn in the sheet in portrait and in the side panel in
    /// landscape, so a turn builds it again.
    ///
    /// Each step starts at the top of a screen a turn has just built, once the
    /// other host's copy has gone, and only scrolls and types in portrait. The
    /// form is barely taller than the sheet at its middle detent, so a search
    /// that starts lower flings its target past the top, and a swipe down at
    /// the top of the form lowers the sheet. In landscape the keyboard covers
    /// nearly all of the side panel, and typing there drops letters.
    @MainActor
    func testAReviewInProgressSurvivesATurnOfThePhone() {
        let app = startUpright { launchCommunity(scenario: .reviewing) }
        selectCommunityTab(in: app)
        openQueuedSubmission(titled: SeededQueuedHike.photographedTitle, in: app)

        let heading = reviewPhotoHeading(in: app)
        XCTAssertTrue(scrollUntilVisible(heading, in: app), "precondition: the photographs have arrived")
        element("review-photo-remove", in: app).firstMatch.tap()
        let struckOff = "Photos (\(SeededQueuedHike.photoCount - 1) of \(SeededQueuedHike.photoCount))"
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { heading.label == struckOff },
            "precondition: one photograph is struck off"
        )

        turnThereAndBack(in: app)
        XCTAssertTrue(scrollUntilVisible(heading, in: app), "the review still has its photographs")
        XCTAssertEqual(heading.label, struckOff, "with the one struck off still struck off")

        turnThereAndBack(in: app)
        let field = element("review-title-field", in: app)
        XCTAssertTrue(correctTitle(of: field, to: Self.correctedTitle), "precondition: the title is corrected")
        commitKeyboardEdit(in: app)

        turnThereAndBack(in: app)
        XCTAssertEqual(field.value as? String, Self.correctedTitle, "the title is still as corrected")
    }

    /// Turns the phone on its side and back, each time waiting for the screen
    /// the turn built to be the only review up.
    @MainActor
    private func turnThereAndBack(in app: XCUIApplication) {
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            turn(app, to: orientation)
            XCTAssertTrue(waitForOneReview(in: app), "the review is still open, in one host")
        }
    }

    /// Where to tap the title to put the caret after its text. The field is
    /// right-aligned, so a tap any further in lands on the last letters.
    private static let endOfTheTitle = CGVector(dx: 0.99, dy: 0.5)

    /// Replaces the title a key at a time from its end, and checks that the
    /// field took it.
    ///
    /// Not ``replaceText(of:with:)``: its three taps on this field open the
    /// edit menu or leave the caret at the start, and the new title is typed
    /// into the old one. What is trusted is what the field reads back, and an
    /// attempt that left anything else is made again.
    @MainActor
    private func correctTitle(of field: XCUIElement, to text: String) -> Bool {
        waitUntil(timeout: UITestTimeout.navigation) {
            if field.value as? String == text { return true }
            field.coordinate(withNormalizedOffset: Self.endOfTheTitle).tap()
            let typed = field.value as? String ?? ""
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count))
            field.typeText(text)
            return field.value as? String == text
        }
    }

    /// Whether the screen a turn has built is the only review up, at its top.
    /// For a moment after a turn both hosts' copies are, and the one going
    /// still holds what it had.
    @MainActor
    private func waitForOneReview(in app: XCUIApplication) -> Bool {
        let titleFields = app.descendants(matching: .any).matching(identifier: "review-title-field")
        return waitUntil(timeout: UITestTimeout.navigation) { titleFields.count == 1 }
    }

    /// The review screen's Photos heading, by its prefix: the rest of it is how
    /// many arrived, which is the number that goes onto the listing.
    @MainActor
    private func reviewPhotoHeading(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Photos"))
            .firstMatch
    }

    /// Opens a queued submission and waits for its preview to have loaded.
    @MainActor
    private func openQueuedSubmission(titled title: String, in app: XCUIApplication) {
        let row = communityRow(titled: title, in: app)
        XCTAssertTrue(
            awaitCommunityAnswer(row, in: app),
            "\"\(title)\" should be waiting before it can be opened"
        )
        row.tap()
        // The *Submission* header and not the decision under it: the sheet
        // opens at its middle detent and a `Form` builds its rows lazily, so
        // the buttons at the foot are not in the tree until a test scrolls to
        // them.
        XCTAssertTrue(
            app.staticTexts["Submission"].waitForExistence(timeout: UITestTimeout.trace),
            "the review screen should have drawn what is being decided"
        )
    }
}
