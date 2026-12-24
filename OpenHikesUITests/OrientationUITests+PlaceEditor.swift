//
//  OrientationUITests+PlaceEditor.swift
//  OpenHikesUITests
//
//  *Edit Place*'s form through a turn of the phone.
//

import XCTest

extension OrientationUITests {
    private static let changedPlaceName = "Ferry"
    private static let placeNote = "Closed in winter"

    /// Turning the phone with *Edit Place* up leaves the form up as it was, and
    /// what was typed before the turns is what Save keeps.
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
        let note = element("hike-place-note-field", in: app)
        XCTAssertTrue(replaceText(of: note, with: Self.placeNote), "precondition: a note is typed")
        XCTAssertTrue(replaceText(of: name, with: Self.changedPlaceName), "precondition: a name is typed")

        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            turn(app, to: orientation)
            XCTAssertTrue(waitForOneHost(of: "hike-place-name-field", in: app), "a turn leaves the form up")
            XCTAssertEqual(name.value as? String, Self.changedPlaceName, "with the name that was typed")
            XCTAssertEqual(note.value as? String, Self.placeNote, "and the note")
        }

        tapWhenReady(app.buttons["hike-place-save"])
        XCTAssertTrue(name.waitForNonExistence(timeout: UITestTimeout.navigation), "Save closes the form")
        XCTAssertEqual(element("hike-place-title", in: app).label, Self.changedPlaceName, "and keeps the name")
        XCTAssertEqual(element("hike-place-note", in: app).label, Self.placeNote, "and the note")
    }
}
