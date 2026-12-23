//
//  ScreenshotUITests+SystemElements.swift
//  OpenHikesUITests
//
//  A sheet's handle, MapKit's compass and its location dot. The system draws
//  them with a label and no identifier, so they are found by the English label,
//  and `Scripts/lib/screenshots.sh` pins the simulator to English.
//

import XCTest

extension ScreenshotUITests {
    /// The handle at the top of a sheet with detents.
    @MainActor
    func screenshotSheetGrabber(in app: XCUIApplication) -> XCUIElement {
        app.buttons["Sheet Grabber"]
    }

    /// The compass MapKit shows only while the map is turned off north.
    @MainActor
    func screenshotCompass(in app: XCUIApplication) -> XCUIElement {
        app.buttons["Compass"]
    }

    /// MapKit's animated location dot, which is a map annotation.
    @MainActor
    func screenshotUserLocation(in app: XCUIApplication) -> XCUIElement {
        app.otherElements.matching(NSPredicate(format: "label == %@", "My Location")).firstMatch
    }
}
