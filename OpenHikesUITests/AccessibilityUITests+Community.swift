//
//  AccessibilityUITests+Community.swift
//  OpenHikesUITests
//
//  The withdrawal form's audits, which need a hike that was sent, and the
//  review screen's.

import XCTest

extension AccessibilityUITests {
    /// The withdrawal form for a hike that is waiting for review. Shared first
    /// and not seeded: without a submission the form draws nothing.
    @MainActor
    func testCommunityWithdrawalFormPassesAccessibilityAudit() throws {
        let app = shareTheImportedHike(scenario: .seeded)

        tapWhenReady(element("community-share-button", in: app))
        tapWhenReady(element("community-withdraw-button", in: app))
        XCTAssertTrue(
            element("community-withdrawal-note", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the audit is worth nothing against a form that has not drawn yet"
        )

        try audit(app)
    }

    /// The same form for a published hike, whose footer and status row say
    /// something else, and then the message to copy that stands in for the
    /// whole form where there is no mail app. A simulator has none.
    @MainActor
    func testPublishedWithdrawalFormAndFallbackPassAccessibilityAudit() throws {
        let app = shareTheImportedHike(scenario: .published)

        // Out and in again: the check that turns *awaiting review* into
        // *published* runs from a `.task(id: hike.id)`, and a submission does
        // not change the id. It has run once already, before there was a
        // submission.
        popScreen(in: app)
        openHikeDetail(in: app)

        tapWhenReady(element("community-share-button", in: app))
        let withdraw = element("community-withdraw-button", in: app)
        XCTAssertTrue(
            withdraw.waitForExistence(timeout: UITestTimeout.existence),
            "a published hike should offer Ask for Removal in a menu"
        )
        tapWhenReady(withdraw)
        XCTAssertTrue(
            element("community-withdrawal-note", in: app)
                .waitForExistence(timeout: UITestTimeout.existence)
        )

        try audit(app)

        tapWhenReady(element("community-withdrawal-send", in: app))
        XCTAssertTrue(
            element("community-withdrawal-fallback-text", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a simulator has no mail app, so the handoff lands in the fallback"
        )

        try audit(app)
    }

    /// The review screen: a stranger's text and photographs, and under them the
    /// two decisions.
    @MainActor
    func testCommunityReviewScreenPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .reviewing)
        selectCommunityTab(in: app)
        let row = communityRow(titled: SeededQueuedHike.photographedTitle, in: app)
        XCTAssertTrue(
            row.waitForExistence(timeout: UITestTimeout.existence),
            "the queue should have drawn before one of its rows is opened"
        )
        row.tap()
        XCTAssertTrue(
            app.staticTexts["Submission"].waitForExistence(timeout: UITestTimeout.existence),
            "the review screen should have drawn before it is swept"
        )

        try audit(app)
    }
}
