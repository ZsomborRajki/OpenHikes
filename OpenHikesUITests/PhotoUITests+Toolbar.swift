//
//  PhotoUITests+Toolbar.swift
//  OpenHikesUITests
//
//  *Show where this was taken* and *Share* destroy nothing and share one glass
//  capsule. *Delete* is on the far side of a ``GlassToolbarSpacer``, so that it
//  is not a fingertip from them.
//
//  Asserted as an order of frames, because XCUITest cannot see the capsules.

import XCTest

extension PhotoUITests {
    @MainActor
    func assertGalleryToolbarArrangement(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let share = element("photo-share-button", in: app)
        let onMap = element("photo-show-on-map-button", in: app)
        let delete = element("photo-delete-button", in: app)

        XCTAssertTrue(
            share.waitForExistence(timeout: UITestTimeout.existence),
            "the gallery should offer to share the photograph it is showing",
            file: file,
            line: line
        )
        XCTAssertTrue(
            onMap.exists,
            "an anchored photograph should offer to show where it was taken",
            file: file,
            line: line
        )
        XCTAssertLessThan(
            onMap.frame.minX,
            share.frame.minX,
            "share should sit beside the map button rather than across the spacer",
            file: file,
            line: line
        )
        XCTAssertLessThan(
            share.frame.maxX,
            delete.frame.minX,
            "the destructive button should stay on the far side of both",
            file: file,
            line: line
        )
    }
}
