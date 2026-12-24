//
//  OrientationUITests+PlaceEditor.swift
//  OpenHikesUITests
//
//  *Edit Place*'s form through a turn of the phone.
//

import XCTest

extension OrientationUITests {
    private static let changedPlaceName = "Ferry"

    /// Turning the phone with *Edit Place* up leaves the form up as it was.
    /// After the turns, Cancel still drops what was typed, and Save keeps it.
    ///
    /// The place's screen is drawn in the sheet in portrait and in the side
    /// panel in landscape, so a turn replaces the screen that presents the form.
    @MainActor
    func testPlaceEditorKeepsWhatWasTypedThroughRotation() {
        let app = launchUpright(arguments: ["--ui-test-import-gpx=\(PlaceFixture.gpxName)"])
        openHikeDetail(in: app, titled: PlaceFixture.hikeTitle)
        openPlace(named: PlaceFixture.ownPlace, in: app)
        tapWhenReady(app.buttons["hike-place-edit"])
        let name = app.textFields["hike-place-name-field"]
        XCTAssertTrue(replaceText(of: name, with: Self.changedPlaceName), "precondition: a name is typed")

        turn(app, to: .landscapeLeft)
        XCTAssertTrue(waitForOneHost(of: "hike-place-name-field", in: app), "the form is still up in landscape")
        XCTAssertEqual(name.value as? String, Self.changedPlaceName, "turning to landscape keeps what was typed")

        turn(app, to: .portrait)
        XCTAssertTrue(waitForOneHost(of: "hike-place-name-field", in: app), "and back in portrait")
        XCTAssertEqual(name.value as? String, Self.changedPlaceName, "and turning back does too")

        tapWhenReady(app.buttons["hike-place-edit-cancel"])
        XCTAssertTrue(name.waitForNonExistence(timeout: UITestTimeout.navigation), "Cancel closes the form")
        tapWhenReady(app.buttons["hike-place-edit"])
        XCTAssertTrue(name.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertEqual(name.value as? String, PlaceFixture.ownPlace, "and Edit starts from the place as it is saved")

        XCTAssertTrue(replaceText(of: name, with: Self.changedPlaceName))
        tapWhenReady(app.buttons["hike-place-save"])
        XCTAssertTrue(name.waitForNonExistence(timeout: UITestTimeout.navigation), "Save closes the form")
        XCTAssertEqual(element("hike-place-title", in: app).label, Self.changedPlaceName, "and keeps the change")
    }
}
