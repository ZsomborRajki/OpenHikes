//
//  OrientationUITests+PlaceAdder.swift
//  OpenHikesUITests
//
//  *Add Place*'s form through a turn of the phone.
//

import XCTest

extension OrientationUITests {
    private static let typedPlaceName = "Lookout"

    /// Turning the phone with *Add Place*'s form up leaves the form as it was.
    ///
    /// The form is drawn in the sheet in portrait and in the side panel in
    /// landscape, so a turn replaces it. This follows the name; the Simulator
    /// has no camera, so `HikePlaceAdderSessionTests` follows a picture.
    @MainActor
    func testPlaceAdderKeepsWhatWasTypedThroughRotation() {
        let app = launchUpright(arguments: ["--ui-test-import-gpx=\(PlaceFixture.gpxName)"])
        openPlaceAdder(in: app)
        let name = app.textFields["hike-place-adder-name"]
        XCTAssertTrue(replaceText(of: name, with: Self.typedPlaceName), "precondition: a name is typed")

        turn(app, to: .landscapeLeft)
        XCTAssertTrue(waitForOneHost(of: "hike-place-adder-name", in: app), "the form is still up in landscape")
        XCTAssertEqual(name.value as? String, Self.typedPlaceName, "turning to landscape keeps what was typed")

        turn(app, to: .portrait)
        XCTAssertTrue(waitForOneHost(of: "hike-place-adder-name", in: app), "and back in portrait")
        XCTAssertEqual(name.value as? String, Self.typedPlaceName, "and turning back does too")
    }
}
