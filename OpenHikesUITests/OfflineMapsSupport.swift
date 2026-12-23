//
//  OfflineMapsSupport.swift
//  OpenHikesUITests
//
//  *Offline Maps*, opened from the row at the foot of *Map Modes*, for the
//  suites that need its list: `OfflineMapsUITests` and the audit. A launch
//  lists nothing unless it names the stand-in list
//  (``OfflineMapsFixture/seededArguments``), and even then it has no download
//  session, so nothing downloads.
//

import XCTest

nonisolated enum OfflineMapsFixture {
    /// The ten areas of `OfflineCountriesSeed.json`.
    static let seededArguments = ["--ui-test-offline-countries=seeded"]
    /// The ten again, with Slovenia on the device with its zoom 15.
    static let downloadedArguments = ["--ui-test-offline-countries=downloaded"]
    /// A list that cannot be loaded.
    static let refusedArguments = ["--ui-test-offline-countries=refused"]
}

extension XCTestCase {
    /// Opens *Map Modes*, then *Offline Maps* from the row at its foot, and
    /// waits for the list's title.
    @MainActor
    func openOfflineMaps(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        openMapModes(in: app, file: file, line: line)
        scrollToTap(element("map-modes-offline-maps", in: app), in: app)
        XCTAssertTrue(
            app.navigationBars["Offline Maps"].waitForExistence(timeout: UITestTimeout.navigation),
            "the row at the foot of Map Modes should open Offline Maps",
            file: file,
            line: line
        )
    }
}
