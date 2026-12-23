//
//  PhotoUITests+Seeding.swift
//  OpenHikesUITests
//
//  Which hike the seeded gallery is attached to.
//

import XCTest

extension PhotoUITests {
    /// The seeded photos belong to the hike that was imported, whether or not
    /// it became the selected one: seeded onto the selection, they would leave
    /// an empty gallery that looks like a hike nobody photographed.
    ///
    /// An import takes over the map only if nothing else claimed it while the
    /// file was parsing. `--ui-test-lose-import-selection` puts the launch on
    /// the losing side of that race.
    @MainActor
    func testSeedsPhotosOntoAnImportedHikeThatLostTheSelection() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-photos=2",
                "--ui-test-lose-import-selection",
            ]
        )

        openHikeDetail(in: app)

        let strip = element("hike-photo-strip", in: app)
        XCTAssertTrue(
            strip.waitForExistence(timeout: UITestTimeout.existence),
            "the photos should have been seeded onto the imported hike rather "
                + "than onto whatever the map ended up showing"
        )
        XCTAssertTrue(scrollIntoView(strip, in: app))
        XCTAssertTrue(
            photoTile(at: 2, of: 2, in: app).waitForExistence(
                timeout: UITestTimeout.navigation
            ),
            "and both of them should be on it"
        )
    }
}
