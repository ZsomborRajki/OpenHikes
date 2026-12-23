//
//  MapModesUITests.swift
//  OpenHikesUITests
//
//  *Map Modes*: that the pill on the map opens it, that a card chosen there is
//  the map drawn behind it, and that it can present at all. The sheet is
//  attached inside the map sheet's contents, and which view a presentation is
//  attached to is resolved only by a running app.
//

import XCTest

nonisolated final class MapModesUITests: XCTestCase {
    /// Open, choose, see the map behind change, close, and find the choice
    /// held.
    ///
    /// The map's own credit line shows that the map changed. MapKit draws its
    /// own for Apple's maps, so with the hiking routes off the line is there
    /// over the OpenHikes map and gone over Apple Maps.
    @MainActor
    func testChoosingAMapChangesTheMapBehindTheSheet() {
        let app = launchApp()
        XCTAssertEqual(
            element("map-modes-button", in: app).label,
            "Map Modes",
            "a glyph is not a label, so the button names what it opens"
        )
        let credit = element("map-attribution", in: app)
        XCTAssertTrue(
            credit.waitForExistence(timeout: UITestTimeout.navigation),
            "OpenStreetMap, the default, is credited on the map"
        )

        openMapModes(in: app)
        let openStreetMap = element("provider-row-osm", in: app)
        XCTAssertTrue(openStreetMap.isSelected, "the map being drawn should be the selected card")
        // The routes are credited over any map, Apple's included, so the line
        // tells the two maps apart only without them.
        let clean = element("hiking-routes-off", in: app)
        clean.tap()
        XCTAssertTrue(waitUntilSelected(clean), "the clean map should become the chosen picture")
        XCTAssertTrue(
            element("tile-attribution", in: app).exists,
            "the cards' credits should stand along the foot of the sheet"
        )

        let appleMaps = element("provider-row-apple_maps", in: app)
        appleMaps.tap()
        XCTAssertTrue(waitUntilSelected(appleMaps), "the tapped map should become the selected one")
        XCTAssertFalse(openStreetMap.isSelected)
        XCTAssertTrue(
            waitUntil { !credit.exists },
            "the map behind the sheet should be Apple's by now, which draws its own credit"
        )

        closeMapModes(in: app)
        XCTAssertTrue(
            element("map-sheet", in: app).exists,
            "closing Map Modes should leave the map sheet up"
        )

        openMapModes(in: app)
        XCTAssertTrue(
            element("provider-row-apple_maps", in: app).isSelected,
            "the choice should hold once the sheet has been closed and opened again"
        )
    }

    /// OpenHikes Dark is the second card, and is chosen like any other: its
    /// summary stands under the row, and the map behind credits OpenStreetMap,
    /// whose data it is drawn from.
    ///
    /// A UI launch reaches no tile server, and no raster tiles stand behind
    /// this map, so neither the card nor the map draws a tile.
    @MainActor
    func testTheDarkMapIsTheSecondCardAndCanBeChosen() {
        let app = launchApp()
        openMapModes(in: app)
        let light = element("provider-row-osm", in: app)
        let dark = element("provider-row-osm_dark", in: app)
        let apple = element("provider-row-apple_maps", in: app)
        XCTAssertTrue(dark.waitForExistence(timeout: UITestTimeout.navigation), "Map Modes should offer the dark map")
        XCTAssertEqual(dark.label, "OpenHikes Dark")
        XCTAssertTrue(
            light.frame.maxX <= dark.frame.minX && dark.frame.maxX <= apple.frame.minX,
            "the dark map should stand between the OpenHikes map and Apple's — \(light.frame), \(dark.frame), "
                + "\(apple.frame)"
        )

        dark.tap()
        XCTAssertTrue(waitUntilSelected(dark), "the tapped map should become the selected one")
        XCTAssertFalse(light.isSelected)
        let summary = element("map-style-summary", in: app)
        XCTAssertTrue(
            waitUntil { summary.label.contains("dark colors") },
            "the summary under the row should be the dark map's — \(summary.label)"
        )

        closeMapModes(in: app)
        XCTAssertTrue(
            element("map-attribution", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the dark map is drawn from OpenStreetMap's data, and credits it on the map"
        )
        openMapModes(in: app)
        XCTAssertTrue(
            element("provider-row-osm_dark", in: app).isSelected,
            "the choice should hold once the sheet has been closed and opened again"
        )
    }

    /// OpenHikes Terrain is the third card, with a summary of its own, and the
    /// map behind credits the heights its relief is shaded from beside
    /// OpenStreetMap. No tile is drawn here either.
    @MainActor
    func testTheTerrainMapIsTheThirdCardAndCanBeChosen() {
        let app = launchApp()
        openMapModes(in: app)
        let dark = element("provider-row-osm_dark", in: app)
        let terrain = element("provider-row-osm_terrain", in: app)
        let apple = element("provider-row-apple_maps", in: app)
        XCTAssertTrue(
            terrain.waitForExistence(timeout: UITestTimeout.navigation),
            "Map Modes should offer the terrain map"
        )
        XCTAssertEqual(terrain.label, "OpenHikes Terrain")
        XCTAssertTrue(
            dark.frame.maxX <= terrain.frame.minX && terrain.frame.maxX <= apple.frame.minX,
            "the terrain map should stand between the dark map and Apple's — \(dark.frame), \(terrain.frame), "
                + "\(apple.frame)"
        )

        terrain.tap()
        XCTAssertTrue(waitUntilSelected(terrain), "the tapped map should become the selected one")
        let summary = element("map-style-summary", in: app)
        XCTAssertTrue(
            waitUntil { summary.label.contains("shaded hills") },
            "the summary under the row should be the terrain map's — \(summary.label)"
        )

        closeMapModes(in: app)
        let credit = element("map-attribution", in: app)
        XCTAssertTrue(
            credit.waitForExistence(timeout: UITestTimeout.navigation),
            "the terrain map is drawn from OpenStreetMap's data, and credits it on the map"
        )
        XCTAssertTrue(
            waitUntil { credit.label.contains("Copernicus") },
            "the heights its relief is shaded from should be credited on the map — \(credit.label)"
        )
        openMapModes(in: app)
        XCTAssertTrue(
            element("provider-row-osm_terrain", in: app).isSelected,
            "the choice should hold once the sheet has been closed and opened again"
        )
    }

    /// A sheet stays a sheet with the phone on its side, where one left to
    /// adapt would cover the map it is choosing.
    ///
    /// The map may show above the sheet or beside it: a phone on its side draws
    /// the sheet as a card in the middle of the bottom edge, and one taller
    /// than the window reaches its top.
    @MainActor
    func testMapModesLeavesTheMapInViewInLandscape() {
        let app = launchApp()
        turn(app, to: .landscapeLeft)

        openMapModes(in: app)
        let window = windowFrame(of: app)
        let title = element("map-modes-title", in: app).frame
        let close = element("map-modes-close", in: app).frame
        let mapAbove = title.minY > window.minY + window.height * Self.leastMapShare
        let mapBeside = close.maxX < window.maxX - window.width * Self.leastMapShare
        XCTAssertTrue(
            mapAbove || mapBeside,
            "the sheet should leave the map in view above it or beside it — title \(title), ✕ \(close), "
                + "window \(window)"
        )
        closeMapModes(in: app)
    }

    /// *Hiking Routes*, as two pictures under the cards: the routes are chosen
    /// at first, and the clean map takes them off the map behind the sheet.
    ///
    /// Read off the credit line over Apple's map, which names OpenStreetMap
    /// there only while the layer is on. A UI launch fetches no squares, so the
    /// routes themselves never show.
    @MainActor
    func testHikingRoutesPicturesSwitchTheLayer() {
        let app = launchApp()
        openMapModes(in: app)
        let apple = element("provider-row-apple_maps", in: app)
        XCTAssertTrue(apple.waitForExistence(timeout: UITestTimeout.navigation))
        apple.tap()
        XCTAssertTrue(waitUntilSelected(apple), "the tapped map should become the selected one")

        let clean = element("hiking-routes-off", in: app)
        let routes = element("hiking-routes-on", in: app)
        XCTAssertTrue(routes.isSelected, "the routes are on until they are switched off")
        XCTAssertFalse(clean.isSelected)
        XCTAssertEqual(routes.label, "Hiking Routes")
        let credit = element("map-attribution", in: app)
        XCTAssertTrue(
            waitUntil { credit.exists && credit.label.contains("OpenStreetMap") },
            "over Apple's map, the line should credit the routes drawn over it"
        )

        clean.tap()
        XCTAssertTrue(waitUntilSelected(clean), "the tapped picture should become the chosen one")
        XCTAssertFalse(routes.isSelected)
        XCTAssertTrue(
            waitUntil { !credit.exists },
            "with the routes off, Apple's map owes its line nothing"
        )

        closeMapModes(in: app)
        openMapModes(in: app)
        XCTAssertTrue(
            element("hiking-routes-off", in: app).isSelected,
            "the choice should hold once the sheet has been closed and opened again"
        )
    }

    /// How much of the window the map has to keep, as a share of its height
    /// above the sheet or of its width beside it, to count as in view.
    private static let leastMapShare: CGFloat = 0.1

    /// A place card leaves the map live behind it, the pill included, while the
    /// map sheet is presenting the card. So the card has to present *Map Modes*
    /// itself.
    @MainActor
    func testMapModesOpensOverAPlaceCard() {
        let app = launchApp(arguments: PlaceFixture.aroundArguments)
        let card = openFoundPlaceCard(in: app)

        openMapModes(in: app)
        closeMapModes(in: app)
        XCTAssertTrue(card.exists, "the card should still be up under it")

        app.buttons["places-around-card-close"].tap()
        XCTAssertTrue(waitUntil { !card.exists })
        // A sheet queued behind the card comes up once the card has finished
        // going, so this waits out that much.
        XCTAssertFalse(
            element("map-modes-title", in: app).waitForExistence(timeout: UITestTimeout.brief),
            "closing the card should bring nothing back"
        )
    }

    /// *Offline Maps* is pushed onto the map sheet, which is under the card
    /// *Map Modes* came up over. So the card goes first, or the list would open
    /// behind it.
    @MainActor
    func testOfflineMapsFromMapModesOverAPlaceCardClosesTheCard() {
        let app = launchApp(arguments: PlaceFixture.aroundArguments)
        let card = openFoundPlaceCard(in: app)

        openMapModes(in: app)
        scrollToTap(element("map-modes-offline-maps", in: app), in: app)

        XCTAssertTrue(waitUntil { !card.exists }, "the card should close for the list")
        XCTAssertTrue(
            app.navigationBars["Offline Maps"].waitForExistence(timeout: UITestTimeout.navigation),
            "Offline Maps should open once the card has gone"
        )
    }

    /// The trail maker's place card leaves the map live too.
    @MainActor
    func testMapModesOpensOverTheMakersPlaceCard() {
        let app = launchApp()
        let card = openMakersPlaceCard(in: app)

        openMapModes(in: app)
        closeMapModes(in: app)
        XCTAssertTrue(card.exists, "the card should still be up under it")
    }

    /// Which sheet presents *Map Modes* follows the cards' appearing and going.
    /// A card taken through a turn of the phone and closed must leave the map
    /// sheet the presenter again, or the pill opens nothing.
    @MainActor
    func testMapModesOpensAfterACardWentThroughARotation() {
        let app = launchApp(arguments: PlaceFixture.aroundArguments)
        let card = openFoundPlaceCard(in: app)

        turn(app, to: .landscapeLeft)
        turn(app, to: .portrait)
        XCTAssertTrue(card.waitForExistence(timeout: UITestTimeout.navigation), "the card should survive the turn")
        app.buttons["places-around-card-close"].tap()
        XCTAssertTrue(waitUntil { !card.exists })

        openMapModes(in: app)
        closeMapModes(in: app)
    }
}
