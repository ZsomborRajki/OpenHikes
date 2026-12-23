//
//  AccessibilityUITests+Commons.swift
//  OpenHikesUITests
//
//  Wikimedia Commons photographs: in the strip and the gallery of a route from
//  OpenStreetMap, and on the screens a pin on the *Community* map opens.

import XCTest

extension AccessibilityUITests {
    /// The preview's strip with the sentence under it, and the gallery page
    /// with its credit, whose two links go to the photograph's page and to its
    /// licence.
    @MainActor
    func testCommonsPhotosPassAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .commons)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededCuratedTrail.loopTitle, in: app)
        let attribution = element("community-commons-attribution", in: app)
        XCTAssertTrue(
            attribution.waitForExistence(timeout: UITestTimeout.trace)
                || scrollUntilVisible(attribution, in: app),
            "the audit is worth nothing against a strip whose Commons photographs have not landed"
        )
        try audit(app)

        // The fourth page is the first from Commons: the loop's three
        // contributed photographs come before it.
        tapWhenReady(communityPhotoTile(at: 0, in: app), timeout: UITestTimeout.trace)
        XCTAssertTrue(photoGallery(in: app).waitForExistence(timeout: UITestTimeout.navigation))
        for page in 2...(SeededContribution.photoCount + 1) {
            swipeToPhoto(page, of: SeededContribution.photoCount + SeededCommons.count, in: app)
        }
        XCTAssertTrue(
            element("photo-source-link", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the gallery should be on a Commons photograph, with its credit drawn, before it is swept"
        )
        try audit(app)
    }

    /// The screen a photograph's pin opens. Whether *Plan a Trail Here* fits
    /// its button is not checked: the audit leaves clipped text out.
    @MainActor
    func testCommonsPhotoScreenPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .commons)
        selectCommunityTab(in: app)
        tapWhenReady(communityCommonsPhotoPin(in: app), timeout: UITestTimeout.trace)
        XCTAssertTrue(
            element("commons-photo-plan-trail", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the audit is worth nothing before the photograph's screen is up"
        )
        try audit(app)
    }

    /// The grid a group of pins opens. Its tiles are pictures and nothing else,
    /// so each has to carry its own name: the credit and the date.
    @MainActor
    func testCommonsPhotoGroupPassesAccessibilityAudit() throws {
        let app = launchCommunity(scenario: .commons)
        selectCommunityTab(in: app)
        tapWhenReady(communityCommonsPhotoGroup(in: app), timeout: UITestTimeout.trace)
        XCTAssertTrue(
            element("commons-photo-group-0", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the audit is worth nothing before the group's grid is up"
        )
        try audit(app)
    }
}
