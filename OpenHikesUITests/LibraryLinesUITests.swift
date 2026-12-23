//
//  LibraryLinesUITests.swift
//  OpenHikesUITests
//
//  Three of the hiker's own trails side by side on the map, opened one after
//  another. MapKit draws a line as pixels, so this asserts only that each trail
//  opens and the list comes back.
//
//  It is here as much for `Scripts/render-trace.sh --suite LibraryLinesUITests
//  --all`: every selection takes one line out of the library and gives the last
//  one back, and a change that lets that re-run SwiftUI shows up in this test's
//  steps.
//

import XCTest

/// The trails `--ui-test-seed-nearby-trails` adds, newest first, so in the
/// order the list draws them: see `SeededLibraryFixture.nearbyTrails`. At file
/// scope for the reason `HikeOrderUITests`' seeded count is.
private let nearbyTrailTitles = ["Malerwinkel Loop", "Rinnkendlsteig", "Gotzenalm"]

/// Between the three trailheads, so the map starts looking at all of them.
private let nearbyTrailsMapStart = "47.592,12.992"

nonisolated final class LibraryLinesUITests: XCTestCase {
    @MainActor
    func testNearbyTrailsOpenOneAfterAnother() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-seed-nearby-trails",
            "--ui-test-map-start=\(nearbyTrailsMapStart)",
        ])
        for title in nearbyTrailTitles {
            awaitHikeRow(titled: title, in: app)
        }

        for title in nearbyTrailTitles {
            openHikeDetail(in: app, titled: title)
            popScreen(in: app)
            awaitHikeRow(titled: title, in: app)
        }
    }
}
