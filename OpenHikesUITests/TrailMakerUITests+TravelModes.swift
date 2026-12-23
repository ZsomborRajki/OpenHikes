import XCTest

extension TrailMakerUITests {
    /// A segment of the system's segmented control, found by the word it is
    /// spoken by. Its content's own identifiers are not guaranteed to reach
    /// the automation through the control, the way a `Menu`'s entries do not.
    private func travelMode(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.segmentedControls["trail-draft-mode"].buttons[label]
    }

    @MainActor
    func testTravelModeIconsChangeTheRouteAndKeepTheStops() {
        let (app, map) = launchTrailMaker()
        let hiking = travelMode("Hiking", in: app)
        XCTAssertEqual(
            app.segmentedControls["trail-draft-mode"].buttons.element(boundBy: 0).label,
            "Hiking",
            "Hiking should be the first travel mode"
        )
        XCTAssertTrue(hiking.isSelected)
        drawTrailPoints(Array(Self.trailSpots.prefix(2)), on: map, in: app)

        for mode in ["Walking", "Cycling", "Driving"] {
            let button = travelMode(mode, in: app)
            XCTAssertTrue(button.isHittable)
            button.tap()
            XCTAssertTrue(waitUntil { button.isSelected })
            XCTAssertFalse(hiking.isSelected)
            XCTAssertTrue(element("trail-draft-point-2", in: app).exists)
            XCTAssertTrue(element("trail-draft-save", in: app).isEnabled)
            XCTAssertTrue(waitUntil {
                (element("trail-draft-point-2", in: app).value as? String ?? "")
                    .contains("No route found for this travel mode")
            })
        }
        hiking.tap()
        XCTAssertTrue(waitUntil { hiking.isSelected })
        XCTAssertTrue(element("trail-draft-point-2", in: app).exists)
        keepScreenshot("Travel mode selector", of: app)
    }

}
