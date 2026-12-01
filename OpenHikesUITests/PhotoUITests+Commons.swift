//
//  PhotoUITests+Commons.swift
//  OpenHikesUITests
//
//  A hike with no photographs, given Wikimedia Commons' along its line the
//  first time it is opened — see `HikeCommonsPhotos`.
//
//  `--ui-test-hike-commons` stands the seeded source in for Commons, which
//  finds three photographs along any line, so what is driven is the real
//  trigger on the hike's screen, the real copy into the hike and the real
//  strip. No other launch asks Commons about a hike at all.
//

import XCTest

extension PhotoUITests {
    /// A GPX file as Komoot exports one, imported, and its screen opened:
    /// what Commons has along the line lands in the strip, credited.
    @MainActor
    func testAHikeWithNoPhotosFindsCommonsPhotosOnFirstOpen() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-hike-commons",
        ])
        openHikeDetail(in: app)

        let strip = element("hike-photo-strip", in: app)
        XCTAssertTrue(
            strip.waitForExistence(timeout: UITestTimeout.existence),
            "opening a hike with no photos should find what Commons has along it"
        )
        XCTAssertTrue(scrollIntoView(strip, in: app))
        XCTAssertTrue(
            photoTile(at: 3, of: 3, in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "and every one of them should be on the hike"
        )
        XCTAssertTrue(
            element("hike-commons-attribution", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "with a line saying whose they are"
        )
    }
}
