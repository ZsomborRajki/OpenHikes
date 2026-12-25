//
//  CommunityUITests+SwitchingPreviews.swift
//  OpenHikesUITests
//
//  One stranger's preview replaced by another's: a pin tapped over an open
//  preview replaces it and is not pushed on it. See
//  ``SheetPresentation/showCommunityHike(_:)``.
//

import XCTest

extension CommunityUITests {
    private static let pinClearance: CGFloat = 12
    /// A downward pan on open map, to the right of the search pill and pins.
    private static let pinPanX: CGFloat = 0.8
    private static let pinPanStartY: CGFloat = 0.18
    private static let pinPanEndY: CGFloat = 0.36
    private static let pinPanStart = CGVector(dx: pinPanX, dy: pinPanStartY)
    private static let pinPanEnd = CGVector(dx: pinPanX, dy: pinPanEndY)
    private static let pinPanPress: TimeInterval = 0.1

    /// The ridge from its row, then the lake from its pin: the page has to be
    /// the lake's.
    ///
    /// Told by the strip, counted because both hikes have one: the ridge's own
    /// two photographs, and the three Cass contributed to the lake. On the way,
    /// what the pin's callout says is read as VoiceOver has it.
    ///
    /// That way round, because the ridge's framing leaves the lake's pin above
    /// the sheet, and the scramble's leaves it under it.
    @MainActor
    func testOpeningAnotherHikesPinOverAPreviewShowsThatHike() {
        let app = startUpright { launchCommunity(scenario: .seeded) }
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)
        let lastLakePhoto = communityPhotoTile(at: SeededContribution.photoCount - 1, in: app)
        XCTAssertTrue(
            communityPhotoTile(at: SeededHike.ridgePhotoCount - 1, in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "precondition: the ridge's preview shows its photographs"
        )
        XCTAssertFalse(lastLakePhoto.exists, "precondition: and only its own two")

        let lakePin = app.descendants(matching: .any)
            .matching(identifier: "community-hike-pin")
            .matching(NSPredicate(format: "label CONTAINS %@", SeededHike.lakeTitle))
            .firstMatch
        guard revealCommunityPin(lakePin, in: app) else {
            XCTFail("precondition: the lake's entire marker is clear of the top controls and sheet")
            return
        }
        XCTAssertTrue(
            app.navigationBars[SeededHike.ridgeTitle].exists,
            "precondition: revealing the lake marker keeps the ridge's preview open"
        )
        tapWhenReady(lakePin)
        let open = element("community-pin-open", in: app)
        XCTAssertTrue(
            open.waitForExistence(timeout: UITestTimeout.navigation),
            "the lake's pin should open a callout"
        )
        XCTAssertTrue(
            text(endingWith: ", by \(SeededHike.lakeAuthor)", in: app).exists,
            "the callout should say the lake's length in words"
        )
        XCTAssertFalse(
            text(endingWith: "· by \(SeededHike.lakeAuthor)", in: app).exists,
            "and not as it is drawn, with a short unit"
        )
        tapWhenReady(open)

        XCTAssertTrue(
            app.navigationBars[SeededHike.lakeTitle].waitForExistence(timeout: UITestTimeout.navigation),
            "the lake's pin should open the lake's preview"
        )
        XCTAssertTrue(
            lastLakePhoto.waitForExistence(timeout: UITestTimeout.trace),
            "the lake's page shows Cass's three photographs; two is the ridge's page under the lake's title"
        )
    }

    @MainActor
    private func text(endingWith ending: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", ending)).firstMatch
    }

    /// The ridge's framing can leave the lake's marker beside the Dynamic
    /// Island, where XCUITest reports it hittable and its callout does not
    /// open. So it is moved into open map before the test's one tap.
    @MainActor
    private func revealCommunityPin(_ pin: XCUIElement, in app: XCUIApplication) -> Bool {
        guard pin.waitForExistence(timeout: UITestTimeout.navigation) else { return false }
        let window = windowFrame(of: app)
        let search = element("community-search-this-area", in: app)
        let sheet = element("map-sheet", in: app)
        guard search.waitForExistence(timeout: UITestTimeout.navigation),
              sheet.waitForExistence(timeout: UITestTimeout.navigation) else { return false }
        let searchFrame = search.frame
        let sheetFrame = sheet.frame
        guard !searchFrame.isEmpty, !sheetFrame.isEmpty else { return false }
        let top = max(searchFrame.maxY, window.minY) + Self.pinClearance
        let clearMap = CGRect(
            x: window.minX + Self.pinClearance,
            y: top,
            width: window.width - 2 * Self.pinClearance,
            height: sheetFrame.minY - Self.pinClearance - top
        )
        guard !clearMap.isEmpty else { return false }
        if clearMap.contains(pin.frame), isReachable(pin, in: app) { return true }

        let map = element("trail-map", in: app)
        map.coordinate(withNormalizedOffset: Self.pinPanStart)
            .press(forDuration: Self.pinPanPress, thenDragTo: map.coordinate(withNormalizedOffset: Self.pinPanEnd))
        return waitUntil(timeout: UITestTimeout.navigation) {
            pin.exists && clearMap.contains(pin.frame) && isReachable(pin, in: app)
        }
    }
}
