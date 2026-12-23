//
//  MapModesSupport.swift
//  OpenHikesUITests
//
//  *Map Modes*, opened from the pill on the map, for the suites that need a map
//  other than the default.
//

import XCTest

extension XCTestCase {
    /// Opens *Map Modes* from the map's own button and waits for its cards. The
    /// button rides the sheet as far as its middle detent and is gone above it,
    /// so the sheet has to rest at one of those.
    @MainActor
    func openMapModes(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        tapWhenReady(element("map-modes-button", in: app), file: file, line: line)
        XCTAssertTrue(
            element("map-modes-title", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the map-modes button should open Map Modes",
            file: file,
            line: line
        )
    }

    /// Closes *Map Modes* with its ✕ and waits for it to be gone, so that the
    /// next tap lands on what was under it.
    @MainActor
    func closeMapModes(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        element("map-modes-close", in: app).tap()
        XCTAssertTrue(
            waitUntil { !element("map-modes-title", in: app).exists },
            "the ✕ should close Map Modes",
            file: file,
            line: line
        )
    }

    /// Picks a map on *Map Modes* by its provider id, and closes the sheet.
    @MainActor
    func selectMap(
        _ providerID: String,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        openMapModes(in: app, file: file, line: line)
        let card = element("provider-row-\(providerID)", in: app)
        XCTAssertTrue(
            card.waitForExistence(timeout: UITestTimeout.navigation),
            "Map Modes should offer \(providerID)",
            file: file,
            line: line
        )
        card.tap()
        XCTAssertTrue(
            waitUntilSelected(card),
            "the tapped map should become the selected one",
            file: file,
            line: line
        )
        closeMapModes(in: app, file: file, line: line)
    }
}
