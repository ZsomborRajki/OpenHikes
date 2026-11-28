//
//  CommunityUITests+Unblocking.swift
//  OpenHikesUITests
//
//  The way back from a block, which is in Settings and nowhere else — see
//  ``BlockedHikersSettings``.
//

import XCTest

extension CommunityUITests {
    /// A block is undone from a page Settings' menu lists only while somebody
    /// is blocked, so emptying the page takes away the row that opened it.
    ///
    /// What must be left is Settings itself, on its menu, with no row for a
    /// list that has nobody on it: not an empty page with nothing to press,
    /// and not the map with the whole sheet gone because the page closing
    /// took Settings down with it. And the hikes come back, which is what the
    /// hiker did it for.
    @MainActor
    func testUnblockingEveryoneReturnsToTheMenuAndBringsTheHikesBack() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)
        tapWhenReady(element("community-actions-menu", in: app))
        tapWhenReady(element("community-block-button", in: app))
        tapWhenReady(element("community-block-confirm", in: app))
        // The lake row is the half that says the list is back on screen; see
        // `testBlockedHikersSectionPassesAccessibilityAudit` for why the
        // ridge being gone means nothing without it.
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) {
                communityRow(titled: SeededHike.lakeTitle, in: app).exists
                    && !communityRow(titled: SeededHike.ridgeTitle, in: app).exists
            },
            "the page is drawn from a block, so the block has to have landed"
        )

        openSettingsPage(.blocked, in: app)
        XCTAssertTrue(
            element("unblock-hiker", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the page should list the author who was blocked"
        )
        tapWhenReady(element("unblock-everyone", in: app))
        confirmDestructive(
            "Unblock Everyone",
            in: app,
            failureMessage: "unblocking everybody at once should be asked about first"
        )

        XCTAssertTrue(
            app.navigationBars["Settings"].waitForExistence(timeout: UITestTimeout.navigation),
            "a page with nobody on it should return to the menu"
        )
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) {
                !element(SettingsPage.blocked.rawValue, in: app).exists
            },
            "the menu has no row for a list that is empty"
        )
        XCTAssertTrue(
            element(SettingsPage.about.rawValue, in: app).isHittable,
            "Settings itself should still be up, on its menu"
        )

        closeSettings(fromPage: false, in: app)
        XCTAssertTrue(
            communityRow(titled: SeededHike.ridgeTitle, in: app).waitForExistence(timeout: UITestTimeout.existence),
            "an unblocked author's hikes should be listed again"
        )
    }
}
