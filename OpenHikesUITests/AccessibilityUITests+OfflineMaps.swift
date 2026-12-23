//
//  AccessibilityUITests+OfflineMaps.swift
//  OpenHikesUITests
//
//  *Offline Maps*: a search field, an order capsule, two switches and a list
//  whose rows carry their own download buttons. The lists are the ones
//  ``SeededOfflineCountryServer`` stands in with: without them this launch has
//  nothing in it.
//

import XCTest

extension AccessibilityUITests {
    /// Swept at the sheet's middle and not at its full height, where the list
    /// by name draws its letters down the trailing edge: that index is UIKit's
    /// `UIIndexBarAccessoryView`, 15 points wide, which the audit calls too
    /// small to hit and nothing the app sets can size. See
    /// `sectionIndexLetter`.
    @MainActor
    func testOfflineMapsPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: OfflineMapsFixture.seededArguments)
        openOfflineMaps(in: app)
        XCTAssertTrue(
            element("offline-country-AT", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the audit is worth nothing against a list that has not loaded"
        )
        try audit(app)
    }

    /// A downloaded country's row with an offer under its name: with *Extra
    /// Detail* off, Slovenia offers to delete its zoom 15.
    ///
    /// Largest first, because scrolling to the row raises the sheet to the
    /// height the list by name draws its letters at, and that order has none.
    @MainActor
    func testOfflineMapsDownloadedRowPassesAccessibilityAudit() throws {
        let app = launchApp(arguments: OfflineMapsFixture.downloadedArguments)
        openOfflineMaps(in: app)
        XCTAssertTrue(element("offline-country-SI", in: app).waitForExistence(timeout: UITestTimeout.navigation))
        // Flipped while the list is at its head: scrolled, the switch slides
        // under the search field.
        let extraDetail = app.switches.matching(identifier: "offline-maps-extra-detail").firstMatch
        flip(extraDetail)
        let order = element("offline-maps-order-button", in: app)
        tapWhenReady(order)
        tapWhenReady(app.buttons["Largest"])
        XCTAssertTrue(waitUntil { (order.value as? String) == "Largest" }, "the list should be largest first")
        let offer = element("offline-country-SI-remove", in: app)
        XCTAssertTrue(
            offer.waitForExistence(timeout: UITestTimeout.navigation),
            "the audit is worth nothing against a row with no offer on it"
        )
        XCTAssertTrue(scrollIntoView(offer, in: app), "the offer should be on screen when the row is swept")
        try audit(app)
    }
}
