//
//  MapModesUITests.swift
//  OpenHikesUITests
//
//  *Map Modes*: that the pill on the map opens it, that a card chosen there
//  is the map drawn behind it, and that it can present at all — the sheet is
//  attached inside the map sheet's contents, and a locked card presents the
//  paywall from inside that again.
//
//  None of it is a state a unit test can reach. Which view a presentation is
//  attached to is resolved only by a running app, as `MapScreenAlertUITests`
//  says of the alerts.
//

import XCTest

nonisolated final class MapModesUITests: XCTestCase {
    /// The whole trip: open, choose, see the map behind change, close, and
    /// find the choice held.
    ///
    /// The map's own credit line is the witness that the map changed. It
    /// credits the raster map's providers and the routes over it, and MapKit
    /// draws its own for Apple's, so with the routes off it is there over
    /// OpenStreetMap and gone over Apple Maps.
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
        // The routes are OpenStreetMap's and credited over any map, Apple's
        // included, so the line tells the two maps apart only without them.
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

    /// OpenHikes Dark is the second card, beside the map it is the night's
    /// half of, and a subscriber chooses it like any other: its summary
    /// stands under the row, and the map behind keeps OpenStreetMap's
    /// credit, whose data it is drawn from too.
    ///
    /// A launch for UI tests reaches no tile server, and no raster tiles
    /// stand behind this map, so neither the card nor the map draws a tile.
    /// What is held here is the choice.
    @MainActor
    func testTheDarkMapIsTheSecondCardAndCanBeChosen() {
        let app = launchApp(arguments: ["--ui-test-entitled"])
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

    /// OpenHikes Terrain is the third card, after the dark map and ahead
    /// of Apple's, and free: choosing it opens no paywall, the summary is its
    /// own, and the map behind credits the heights its relief is shaded
    /// from beside OpenStreetMap.
    ///
    /// As with the dark map, a launch for UI tests reaches no tile server,
    /// so neither the card nor the map draws a tile. What is held here is
    /// the choice and the credit.
    @MainActor
    func testTheTerrainMapIsTheThirdCardAndFree() {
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
        XCTAssertTrue(waitUntilSelected(terrain), "a free map should become the selected one, with no paywall")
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

    /// Without OpenHikes Pro the dark map's card opens the paywall, which
    /// lists it. It needs no API key, so unlike
    /// `testALockedMapOpensThePaywall` this holds in a build without
    /// `OpenHikes/Secrets.plist` too.
    @MainActor
    func testTheDarkMapNeedsPro() {
        let app = launchApp()
        openMapModes(in: app)
        let dark = element("provider-row-osm_dark", in: app)
        XCTAssertTrue(dark.waitForExistence(timeout: UITestTimeout.navigation))
        // A paid card is disabled while StoreKit has not answered.
        XCTAssertTrue(waitUntil { dark.isEnabled }, "the dark card should be enabled once StoreKit has answered")
        dark.tap()

        XCTAssertTrue(
            element("paywall-restore-button", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the dark map's card should open the paywall without Pro"
        )
        // The paywall's row, told apart from the card behind it by its value.
        // Waited for, because Restore Purchases is not a sign the rows are
        // there: it stands in the paywall's bottom bar from the first frame,
        // while `SubscriptionStoreView` says "Loading Subscription" and draws
        // its marketing content only once StoreKit has handed it the product,
        // which on a loaded machine is seconds later.
        let row = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ AND value BEGINSWITH %@",
            "OpenHikes Dark",
            "The OpenHikes map in dark colors"
        )).firstMatch
        XCTAssertTrue(
            row.waitForExistence(timeout: UITestTimeout.existence),
            "the paywall should list the dark map among what Pro unlocks"
        )
    }

    /// A sheet stays a sheet with the phone on its side, where one left to
    /// adapt would cover the map it is choosing.
    ///
    /// The map may show above the sheet or beside it. A phone on its side
    /// draws the sheet as a card in the middle of the bottom edge, and a
    /// card taller than the window — a build without API keys adds two
    /// notes — reaches its top, with the map still on either side of it.
    @MainActor
    func testMapModesLeavesTheMapInViewInLandscape() {
        let app = launchApp()
        addTeardownBlock {
            await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForLandscape(app))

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

    /// A paid map's card opens the paywall rather than selecting, from a
    /// sheet that is itself presented from inside the map sheet.
    ///
    /// Skipped in a build without `OpenHikes/Secrets.plist`, where the card
    /// is disabled outright and the paywall's route is Settings'
    /// *OpenHikes Pro* row — see
    /// `SettingsUITests.testProIsReachableWithoutMapModes`. The
    /// card's value says so before anything is tapped, and is read first:
    /// whether a disabled card reports itself disabled is the audit's
    /// business, not this skip's.
    @MainActor
    func testALockedMapOpensThePaywall() throws {
        let app = launchApp()
        openMapModes(in: app)

        let paid = element("provider-row-stadia_outdoors", in: app)
        XCTAssertTrue(paid.waitForExistence(timeout: UITestTimeout.navigation))
        try XCTSkipIf(
            (paid.value as? String) == "Needs API key",
            "a paid map's card is disabled in a build with no API key for it"
        )
        // A paid card is also disabled while StoreKit has not answered.
        XCTAssertTrue(waitUntil { paid.isEnabled }, "the paid card should be enabled once StoreKit has answered")
        paid.tap()

        XCTAssertTrue(
            element("map-paywall", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "a locked card should open the paywall"
        )
    }

    /// *Hiking Routes*, as two pictures under the cards: the routes are
    /// chosen at first, and the clean map takes them off the map behind the
    /// sheet, held once the sheet is closed and opened again.
    ///
    /// Over Apple's map the map's credit line is the witness: the layer is
    /// OpenStreetMap's routes, so the line names OpenStreetMap there only
    /// while the layer is drawn. A launch for UI tests fetches no squares, so
    /// the routes themselves never show.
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

    /// A place card leaves the map live behind it, the pill included, and
    /// the map sheet is already presenting the card. *Map Modes* asked for
    /// from under it used to wait, and come up when the card was closed.
    @MainActor
    func testMapModesOpensOverAPlaceCard() {
        let app = launchApp(arguments: PlaceFixture.aroundArguments)
        let card = openFoundPlaceCard(in: app)

        openMapModes(in: app)
        closeMapModes(in: app)
        XCTAssertTrue(card.exists, "the card should still be up under it")

        app.buttons["places-around-card-close"].tap()
        XCTAssertTrue(waitUntil { !card.exists })
        // A sheet that had queued behind the card comes up only once the
        // card has finished going, so this waits out that much.
        XCTAssertFalse(
            element("map-modes-title", in: app).waitForExistence(timeout: UITestTimeout.brief),
            "closing the card should bring nothing back"
        )
    }

    /// *Offline Maps* is pushed onto the map sheet, under the card *Map
    /// Modes* came up over, so the card goes first and the list opens in
    /// front of the map rather than behind the card.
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

    /// The trail maker's place card is the other card that leaves the map
    /// live, and presents *Map Modes* over itself the same way.
    @MainActor
    func testMapModesOpensOverTheMakersPlaceCard() {
        let app = launchApp()
        let card = openMakersPlaceCard(in: app)

        openMapModes(in: app)
        closeMapModes(in: app)
        XCTAssertTrue(card.exists, "the card should still be up under it")
    }

    /// Which sheet presents *Map Modes* follows the cards' own appearing and
    /// going. A card taken through a turn of the phone and closed must leave
    /// the map sheet the presenter again, or the pill opens nothing.
    @MainActor
    func testMapModesOpensAfterACardWentThroughARotation() {
        let app = launchApp(arguments: PlaceFixture.aroundArguments)
        addTeardownBlock {
            await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        }
        let card = openFoundPlaceCard(in: app)

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForLandscape(app))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitForPortrait(app))
        XCTAssertTrue(card.waitForExistence(timeout: UITestTimeout.navigation), "the card should survive the turn")
        app.buttons["places-around-card-close"].tap()
        XCTAssertTrue(waitUntil { !card.exists })

        openMapModes(in: app)
        closeMapModes(in: app)
    }
}
