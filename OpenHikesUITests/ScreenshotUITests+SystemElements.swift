//
//  ScreenshotUITests+SystemElements.swift
//  OpenHikesUITests
//
//  The three things the frames reach that the system draws and the app does
//  not: a sheet's handle, MapKit's compass and its location dot. UIKit and
//  MapKit give each a label and no identifier, so they are found by the
//  English label, as the functional suites find the sheet's handle. The set
//  is shot in English alone, which `Scripts/lib/screenshots.sh` pins the
//  simulator to.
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

    /// MapKit's animated location puck is a map annotation, including on the
    /// Duo where hit testing cannot tell us whether its display is visible.
    @MainActor
    func screenshotUserLocation(in app: XCUIApplication) -> XCUIElement {
        app.otherElements.matching(NSPredicate(format: "label == %@", "My Location")).firstMatch
    }
}
