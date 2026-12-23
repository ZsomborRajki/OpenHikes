//
//  TrailMakerUITests+Editing.swift
//  OpenHikesUITests
//
//  *Edit Route* on a saved drawn trail: the line editor, as on a recording or
//  an import. The maker keeps nothing of how a trail was drawn, so there are
//  no stops to reopen it on.
//

import XCTest

extension TrailMakerUITests {
    private static let drawnTrailName = "Drawn Ridge"

    @MainActor
    func testASavedTrailIsEditedLikeAnyLine() {
        let (app, map) = launchTrailMaker()
        drawTrailPoints(Array(Self.trailSpots.prefix(2)), on: map, in: app)
        element("trail-draft-save", in: app).tap()
        nameTheTrail(Self.drawnTrailName, in: app)
        XCTAssertTrue(
            app.navigationBars[Self.drawnTrailName].waitForExistence(timeout: UITestTimeout.navigation),
            "saving should open the trail it just made"
        )

        openEditRoute(in: app)
        XCTAssertTrue(
            element("route-trim-save", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "Edit Route should open the line editor, not the maker"
        )
    }
}
