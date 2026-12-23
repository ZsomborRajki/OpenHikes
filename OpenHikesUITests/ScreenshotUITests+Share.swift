//
//  ScreenshotUITests+Share.swift
//  OpenHikesUITests
//
//  App Store frame 10, a walk shared as a picture, in a file of its own for
//  the reason most frames have one: `ScreenshotUITests.swift` is at the
//  length the linter allows, and an extension keeps it inside the one suite
//  `Scripts/screenshots.sh` runs.
//

import XCTest

extension ScreenshotUITests {
    /// Which of the hike's photographs the card is put on: the sixth along
    /// the walk, the viewing platform with the Königssee below it — the walk
    /// the card is about, seen from the walk.
    private static let sharePhotoIndex = 5
    private static let shareStripSwipes = 6

    /// The walk the summary leads with, over one of its own photographs: the
    /// distance, the climb, the time and the average speed in one box, the line walked
    /// in another, and OpenHikes signed along the bottom.
    ///
    /// The card editor with no box selected, because that is the picture a
    /// hiker sends. The card is the same upright shape on every device, so
    /// nothing is arranged for a wide one. The photographs go in through the real library
    /// and the real matcher, as frames 01 and 08's do, so the frame skips
    /// without the stamped library.
    @MainActor
    func testCapturesSharingAHike() throws {
        let app = launchApp(arguments: Self.arguments([
            "--ui-test-import-gpx=\(Self.routeFixture)",
            "--ui-test-seed-walks=FullLoop,HalfLoop",
            Self.routeHueArgument,
        ]))
        showMap(of: .share, in: app)
        openHikeDetail(in: app, titled: Self.routeTitle)
        try importDiscoveredPhotos(in: app)

        // The full GPX title is longer than the card's single title line.
        // Rename this in-memory hike through the same editor a hiker uses.
        scrollToTap(app.buttons["Rename hike"], in: app, attempts: 12)
        let name = element("hike-title-field", in: app)
        XCTAssertTrue(name.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(replaceText(of: name, with: "Königssee via Kühroint"))
        submitKeyboardEdit(in: app)
        XCTAssertTrue(name.waitForNonExistence(timeout: UITestTimeout.navigation))

        app.segmentedControls["walk-segment"].buttons["History"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "walk-row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: UITestTimeout.existence), "the seeded walk should be listed")
        row.tap()

        let share = app.buttons["walk-share"]
        XCTAssertTrue(share.waitForExistence(timeout: UITestTimeout.navigation))
        share.tap()
        let stats = waitForWalkShareCard(in: app)

        // The strip draws only the pictures in view, so the sixth is swiped
        // to before it can be tapped.
        let photo = app.buttons["walk-share-photo-\(Self.sharePhotoIndex)"]
        let strip = element("walk-share-pictures", in: app)
        for _ in 0..<Self.shareStripSwipes where !photo.isHittable {
            strip.swipeLeft(velocity: .slow)
        }
        XCTAssertTrue(photo.isHittable, "the hike's photographs should be offered for the card")
        photo.tap()
        XCTAssertTrue(waitUntilSelected(photo), "the card should move to the photograph")
        XCTAssertTrue(walkShareBox(.route, in: app).exists, "and the line walked beside the figures")

        // A first card opens with its figures selected; the frame is of the
        // picture a hiker sends, so their options are put away.
        let controls = element("walk-share-controls", in: app)
        if controls.exists {
            stats.tap()
            XCTAssertTrue(controls.waitForNonExistence(timeout: UITestTimeout.navigation))
        }
        capture(as: .share, of: app)
    }
}
