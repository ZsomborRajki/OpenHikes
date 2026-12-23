//
//  PhotoGallerySupport.swift
//  OpenHikesUITests
//
//  The gestures of the full-screen gallery, shared by every class that opens
//  one: the hiker's own photographs, a shared hike's and Wikimedia Commons' are
//  all the same screen. See `PhotoGallery.swift` in the app.
//
//  It lies over the app in a window of its own, so the sheet and its bar are
//  still in the element tree underneath. That is why leaving it goes through
//  its own *Back* here rather than through ``popScreen(in:)``, which takes the
//  first bar it finds.
//

import XCTest

extension XCTestCase {
    /// The gallery that is open, whichever photographs it is over.
    @MainActor
    func photoGallery(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN %@", ["photo-viewer", "community-photo-viewer"]))
            .firstMatch
    }

    /// Opens the fixture hike, and the first of its `count` photographs full
    /// screen from the strip.
    @MainActor
    func openFirstPhoto(
        of count: Int,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        openHikeDetail(in: app)
        XCTAssertTrue(
            scrollIntoView(element("hike-photo-strip", in: app), in: app),
            "a hike with photos should show the strip they live on",
            file: file,
            line: line
        )
        photoTile(at: 1, of: count, in: app).tap()
        XCTAssertTrue(
            app.navigationBars["1 of \(count)"].waitForExistence(timeout: UITestTimeout.navigation),
            "a tap on the first tile should open the gallery on it",
            file: file,
            line: line
        )
    }

    /// Swipes the gallery on to its next photograph, and waits for it to say
    /// that it is on it.
    @MainActor
    func swipeToPhoto(
        _ page: Int,
        of count: Int,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        photoGallery(in: app).swipeLeft()
        XCTAssertTrue(
            app.navigationBars["\(page) of \(count)"].waitForExistence(timeout: UITestTimeout.navigation),
            "a swipe should turn the gallery to photo \(page)",
            file: file,
            line: line
        )
    }

    /// Goes back from the gallery to the screen it was opened over.
    @MainActor
    func closePhotoGallery(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        tapWhenReady(element("photo-gallery-back-button", in: app), file: file, line: line)
        awaitClosedPhotoGallery(in: app, file: file, line: line)
    }

    /// Waits for the gallery to have gone, however it was closed.
    @MainActor
    func awaitClosedPhotoGallery(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            photoGallery(in: app).waitForNonExistence(timeout: UITestTimeout.navigation),
            "the gallery should have closed",
            file: file,
            line: line
        )
    }
}
