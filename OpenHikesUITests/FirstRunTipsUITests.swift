//
//  FirstRunTipsUITests.swift
//  OpenHikesUITests
//
//  The first-run tips, in the order a first launch meets them, and the rule for
//  a hiker who already has hikes: they are never told how to make one.
//
//  `--ui-test-tips` turns the tips on, and each launch starts from an empty tip
//  store: see `TipLaunch`.
//
//  The tips about the map's own buttons are cards on the map, found as
//  VoiceOver finds them: one element labelled with the tip's title
//  (`MapTipCardView`). The others are TipKit's own views, found by their
//  titles.
//

import XCTest

nonisolated final class FirstRunTipsUITests: XCTestCase {
    /// Where TipKit draws a card's ✕, from the card's top trailing corner.
    private static let closeButtonInset: CGFloat = 27
    private static let firstHikeName = "First Walk"
    /// Saving writes the route and its widget payload, as in `RecordingUITests`.
    private static let saveTimeout: TimeInterval = 20

    /// A path due north from ``waysRoundMapStart``, up the middle of the map,
    /// with a way round every 200 m of it.
    private static let waysRoundGraphName = "ThumseeWaysRound"
    private static let waysRoundMapStart = "47.7184,12.8317"
    /// A line drawn along that path, and a stop on it further on, as fractions
    /// of the map.
    private static let lineStart = CGVector(dx: 0.5, dy: 0.18)
    private static let lineEnd = CGVector(dx: 0.5, dy: 0.31)
    private static let furtherStop = CGVector(dx: 0.5, dy: 0.42)
    /// As in `TrailMakerUITests+Drawing.swift`.
    private static let strokeLiftDuration: TimeInterval = 0.1

    /// One at a time, each waiting for the one before it: the two about the
    /// map's buttons, the *Community* tab's under the picker, and its pill's
    /// once the tab has answered.
    @MainActor
    func testTheMainScreenTipsComeOneAtATime() {
        let app = launchCommunity(scenario: .curated, extraArguments: ["--ui-test-tips"])

        let record = mapTip("Record a Hike", in: app)
        awaitTip(record, in: app, "a first launch explains the record button", timeout: UITestTimeout.trace)
        XCTAssertFalse(mapTip("Make a Trail", in: app).exists, "one tip at a time")
        closeMapTip(record)

        let makeTrail = mapTip("Make a Trail", in: app)
        awaitTip(makeTrail, in: app, "the maker's button is next")
        XCTAssertTrue(record.waitForNonExistence(timeout: UITestTimeout.existence), "a closed tip goes")
        closeMapTip(makeTrail)

        let findTrails = app.staticTexts["Find Trails"]
        awaitTip(findTrails, in: app, "then the Community tab, under its picker")

        let community = app.buttons["Community"]
        XCTAssertTrue(tapUntilSelected(community), "tapping Community should select it")
        XCTAssertTrue(
            findTrails.waitForNonExistence(timeout: UITestTimeout.existence),
            "choosing the tab is what its tip was asking for"
        )

        let searchElsewhere = mapTip("Search Somewhere Else", in: app)
        awaitTip(
            searchElsewhere,
            in: app,
            "the pill's tip arrives once the tab has answered",
            timeout: UITestTimeout.trace
        )
        tapWhenReady(element("community-search-this-area", in: app))
        XCTAssertTrue(
            searchElsewhere.waitForNonExistence(timeout: UITestTimeout.existence),
            "and goes once the pill has been used"
        )
    }

    /// The two tips about making a hike are for a library with nothing in it.
    /// The *Community* tab's is for anybody who has not used the tab yet.
    @MainActor
    func testAHikerWithHikesIsNotToldHowToMakeOne() {
        let app = launchCommunity(
            scenario: .curated,
            extraArguments: ["--ui-test-tips", "--ui-test-seed-hikes=1"]
        )

        awaitTip(
            app.staticTexts["Find Trails"],
            in: app,
            "the Community tab's tip still shows",
            timeout: UITestTimeout.trace
        )
        XCTAssertFalse(mapTip("Record a Hike", in: app).exists, "the record button needs no introduction")
        XCTAssertFalse(mapTip("Make a Trail", in: app).exists, "nor the maker's")
    }

    /// The hike *Record a Hike* asks for is a new hiker's first, so the maker's
    /// button still gets its tip once it is saved. The recording's draft row,
    /// inserted as it starts, must not retire that tip: see
    /// `CreationTipsAudience`.
    @MainActor
    func testTheRecordTipLeavesMakeATrailItsTurn() {
        let app = launchWithLocation(at: UITestFixture.reviewableTrace[0], arguments: ["--ui-test-tips"])
        let record = mapTip("Record a Hike", in: app)
        awaitTip(record, in: app, "a first launch explains the record button", timeout: UITestTimeout.trace)
        startRecording(in: app)
        walkRecordedTrace(UITestFixture.reviewableTrace, in: app)
        stopRecording(named: Self.firstHikeName, in: app)
        XCTAssertTrue(
            app.navigationBars[Self.firstHikeName].waitForExistence(timeout: Self.saveTimeout),
            "the first hike should be saved"
        )
        popScreen(in: app)

        awaitTip(mapTip("Make a Trail", in: app), in: app, "the maker's button is still to be explained")
        XCTAssertFalse(record.exists, "the record button's tip was used")
    }

    /// *Add Place* first, once the walk has a fix to put a place at, then
    /// *Places Nearby* at the head of the sheet it opens. A closed tip stays
    /// closed when the screen comes back.
    @MainActor
    func testTheRecordingTipsComeOneAtATime() {
        let app = launchWithLocation(arguments: ["--ui-test-tips", "--ui-test-trail-points=seeded"])
        startRecording(in: app)
        walkRecordedTrace([UITestFixture.trailheadCoordinate], in: app)

        let markAPlace = app.staticTexts["Mark a Place"]
        awaitTip(markAPlace, in: app, "a walk with a fix explains Add Place")
        closeTip(in: app)

        openRecordingPlaces(in: app)
        let around = app.staticTexts["What’s Around You"]
        awaitTip(around, in: app, "then Places Nearby, at the head of Add Place's sheet")
        closeTip(in: app)
        XCTAssertTrue(around.waitForNonExistence(timeout: UITestTimeout.existence), "a closed tip goes")

        tapWhenReady(element("recording-places-nearby", in: app))
        XCTAssertTrue(
            element("places-nearby-list", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "Places Nearby still opens"
        )
        popScreen(in: app)
        XCTAssertTrue(app.navigationBars["Record Hike"].waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertFalse(
            around.waitForExistence(timeout: UITestTimeout.brief) || markAPlace.exists,
            "and neither comes back"
        )
    }

    /// *Take Another Way* is for a gray route on the map, and goes with the tap
    /// that takes one. A line drawn with a finger first is neither, though its
    /// way is a chosen one as well.
    @MainActor
    func testADrawnLineLeavesTheGrayRouteTipItsTurn() {
        let (app, map) = launchTrailMaker(arguments: [
            "--ui-test-tips",
            "--ui-test-trail-graph=\(Self.waysRoundGraphName)",
            "--ui-test-map-start=\(Self.waysRoundMapStart)",
        ])
        let draw = element("map-draw-route-button", in: app)
        tapWhenReady(draw)
        map.coordinate(withNormalizedOffset: Self.lineStart).press(
            forDuration: Self.strokeLiftDuration,
            thenDragTo: map.coordinate(withNormalizedOffset: Self.lineEnd)
        )
        // The time comes once the line's own paths are found. A stop added
        // before that hands the line to the router, and it is no chosen way.
        XCTAssertTrue(
            element("trail-draft-route-time", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the line should settle on its path"
        )
        draw.tap()

        // The stop's leg is the router's. Adding it is what the maker's first
        // tip asks for, so the second is next.
        dropPin(at: Self.furtherStop, on: map)
        tapInPlaceSheet("trail-place-add-stop", in: app)
        let grayRoute = element("trail-draft-alternative-time", in: app)
        XCTAssertTrue(
            grayRoute.waitForExistence(timeout: UITestTimeout.navigation),
            "the leg to the new stop should offer a way round"
        )
        // The tip is in the route list, below the fold of the sheet's middle
        // height, which is the one that leaves the map in reach.
        dragSheet(to: .full, in: app)
        let anotherWay = app.staticTexts["Take Another Way"]
        awaitTip(anotherWay, in: app, "the gray route is still to be explained")

        dragSheet(to: .middle, in: app)
        grayRoute.tap()
        dragSheet(to: .full, in: app)
        XCTAssertTrue(
            anotherWay.waitForNonExistence(timeout: UITestTimeout.existence),
            "taking one is what the tip was asking for"
        )
    }
}

private extension FirstRunTipsUITests {
    /// The card of a tip about one of the map's buttons, by its title.
    @MainActor
    func mapTip(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.otherElements
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "map-tip", title))
            .firstMatch
    }

    /// Waits for a tip, and leaves a picture behind if it never comes: a tip
    /// that is drawn and missing from the accessibility tree fails exactly like
    /// one that was never drawn.
    @MainActor
    func awaitTip(
        _ tip: XCUIElement,
        in app: XCUIApplication,
        _ message: String,
        timeout: TimeInterval = UITestTimeout.existence,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard !tip.waitForExistence(timeout: timeout) else { return }
        keepScreenshot(message, of: app)
        XCTFail(message, file: file, line: line)
    }

    /// Closes a card on the map with TipKit's ✕, by where it is drawn: the ✕ is
    /// inside the view MapKit leaves out of the tree, and the card's own
    /// *Close* is an accessibility action, which automation cannot perform.
    @MainActor
    func closeMapTip(_ card: XCUIElement) {
        card.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0))
            .withOffset(CGVector(dx: -Self.closeButtonInset, dy: Self.closeButtonInset))
            .tap()
    }

    /// Closes one of TipKit's own views with its ✕, which TipKit puts in the
    /// tree wherever MapKit is not in the way.
    @MainActor
    func closeTip(in app: XCUIApplication) {
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(
            close.waitForExistence(timeout: UITestTimeout.existence),
            "a tip carries its own close button\n\(app.debugDescription)"
        )
        close.tap()
    }
}
