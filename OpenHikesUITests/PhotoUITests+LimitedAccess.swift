//
//  PhotoUITests+LimitedAccess.swift
//  OpenHikesUITests
//
//  *Find Photos of This Hike* while the hiker shares only some of their library.
//

import XCTest

extension PhotoUITests {
    /// A grid of some of the photos offers to share more, and sharing more
    /// leaves out what the hiker had taken out. The stand-in library shares the
    /// rest only from a screen the system's picker could have come up on.
    @MainActor
    func testSharesMorePhotosFromAGridOfSome() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-photo-library=3",
                "--ui-test-shared-library-photos=2",
            ]
        )
        openHikeDetail(in: app)
        scrollToTap(element("photo-discovery-button", in: app), in: app)
        let selection = element("photo-discovery-selection-count", in: app)
        XCTAssertTrue(selection.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertEqual(selection.label, "2 of 2 selected", "the search sees the shared photos alone")
        XCTAssertTrue(element("photo-discovery-limited-access", in: app).exists, "and the grid says so")
        element("discovered-photo-0", in: app).tap()

        tapWhenReady(element("photo-discovery-select-more-button", in: app))

        XCTAssertTrue(
            waitUntil { selection.exists && selection.label == "2 of 3 selected" },
            "the photo just shared should join the grid, ticked"
        )
        XCTAssertFalse(
            element("discovered-photo-0", in: app).isSelected,
            "and the one taken out should stay out"
        )
    }
}
