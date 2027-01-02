//
//  PlaceSupport.swift
//  OpenHikesUITests
//
//  The way onto a saved hike's place screens, for the suites that go there.
//

import XCTest

/// The Thumsee loop with two `<wpt>`s on it: a boathouse the file describes
/// itself, which is the hiker's own place, and a spring carrying an
/// openstreetmap.org link, which is OpenStreetMap's.
nonisolated enum PlaceFixture {
    static let gpxName = "ThumseeLoopPlaces"
    static let hikeTitle = "Thumsee Loop (places)"
    static let ownPlace = "Boathouse"
    static let mappedPlace = "Thumsee Spring"
    /// A summit *Places Around Trail* finds near the loop, from the seeded
    /// OpenStreetMap places.
    static let foundPlace = "Thumsee Kopf"

    /// The hike, with OpenStreetMap's places around it for
    /// ``XCTestCase/openFoundPlaceCard(in:)`` to find.
    static let aroundArguments = [
        "--ui-test-import-gpx=\(gpxName)",
        "--ui-test-trail-points=seeded",
    ]
    /// The hike, with an OpenStreetMap that refuses to be searched.
    static let refusedAroundArguments = [
        "--ui-test-import-gpx=\(gpxName)",
        "--ui-test-trail-points=refused",
    ]
}

/// The chips on *Places Around Trail* and *Places Nearby*, and the line that
/// stands under them while every one is off.
nonisolated enum PlaceKindFixture {
    static let kinds = ["Camp", "Parking", "Shelter", "Summit", "Viewpoint", "Water"]
    /// A kind none of the seeded places is of.
    static let camp = "trail-place-kind-Camp"
    static let shelter = "trail-place-kind-Shelter"
    /// The hut the seeded places have on the line.
    static let shelterName = "Lakeshore Hut"
    static let prompt = "places-choose-kind"
    static let promptText = "Choose a kind of place to look for."
}

extension XCTestCase {
    /// Taps every chip of a places screen off, and waits for the line that
    /// asks for one.
    @MainActor
    func switchOffEveryPlaceKind(in app: XCUIApplication) {
        for kind in PlaceKindFixture.kinds {
            let chip = element("trail-place-kind-\(kind)", in: app)
            XCTAssertTrue(chip.waitForExistence(timeout: UITestTimeout.existence))
            chip.tap()
        }
        XCTAssertTrue(
            element(PlaceKindFixture.prompt, in: app).waitForExistence(timeout: UITestTimeout.existence),
            "with every kind off the screen asks for one"
        )
    }

    /// Opens one of the open hike's places from its row under *Places*.
    @MainActor
    func openPlace(named name: String, in app: XCUIApplication) {
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        scrollToTap(row, in: app)
        let title = element("hike-place-title", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: UITestTimeout.navigation), "a place row should open its screen")
        XCTAssertEqual(title.label, name)
    }

    /// Launches on the fixture hike and opens its *Places Around Trail*.
    @MainActor
    func launchPlacesAround(arguments: [String] = PlaceFixture.aroundArguments) -> XCUIApplication {
        let app = launchApp(arguments: arguments)
        openPlacesAround(in: app)
        return app
    }

    /// Opens the fixture hike and its *Places Around Trail*, which begins to
    /// search as it opens.
    @MainActor
    func openPlacesAround(in app: XCUIApplication) {
        openHikeDetail(in: app, titled: PlaceFixture.hikeTitle)
        scrollToTap(element("hike-place-search", in: app), in: app)
    }

    /// Opens the fixture hike, searches around it, and opens a found place's
    /// card: a sheet that leaves the map and its controls live behind it. For a
    /// launch with ``PlaceFixture/aroundArguments``.
    @MainActor
    @discardableResult func openFoundPlaceCard(in app: XCUIApplication) -> XCUIElement {
        openPlacesAround(in: app)
        XCTAssertTrue(
            element("places-around-nearby", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the search should have answered before a place is opened"
        )
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", PlaceFixture.foundPlace)).firstMatch
        scrollToTap(row, in: app)
        let card = element("places-around-card-title", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: UITestTimeout.navigation), "a found place's row opens its card")
        return card
    }

    /// Opens the fixture hike and *Add Place* from the map's pill.
    @MainActor
    func openPlaceAdder(in app: XCUIApplication) {
        openHikeDetail(in: app, titled: PlaceFixture.hikeTitle)
        let addPlace = element("map-add-place-button", in: app)
        XCTAssertTrue(addPlace.waitForExistence(timeout: UITestTimeout.navigation), "a hike's screen offers Add Place")
        addPlace.tap()
        XCTAssertTrue(
            element("hike-place-adder-title", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the pill opens the form"
        )
    }

    /// Taps *Add* on *Add Place*, which is dimmed until the map has come to rest
    /// under the pin. A tap on a dimmed button is lost without a word.
    @MainActor
    func tapAddOnPlaceAdder(in app: XCUIApplication) {
        let add = app.buttons["hike-place-adder-add"]
        XCTAssertTrue(waitUntil { add.exists && add.isEnabled }, "the form offers Add once the map rests")
        add.tap()
    }

    /// Opens the recording's *Add Place* sheet from the map's camera pill,
    /// where the recording screen offers it.
    @MainActor
    func openRecordingPlaces(in app: XCUIApplication) {
        tapWhenReady(element("map-add-place-button", in: app))
        XCTAssertTrue(
            element("recording-place-sheet", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the pill's Add Place opens the recording's own sheet"
        )
    }

    /// Opens *Places Nearby* for the recording, from the head of its *Add
    /// Place* sheet.
    @MainActor
    func openRecordingPlacesNearby(in app: XCUIApplication) {
        openRecordingPlaces(in: app)
        tapWhenReady(element("recording-places-nearby", in: app))
    }

    /// Moves the map under *Add Place*'s fixed pin: a short press and a drag,
    /// because a held one would drop a pin.
    @MainActor
    func panPlaceMap(in app: XCUIApplication) {
        let map = element("trail-map", in: app)
        map.coordinate(withNormalizedOffset: PlaceMapPan.from)
            .press(forDuration: PlaceMapPan.press, thenDragTo: map.coordinate(withNormalizedOffset: PlaceMapPan.to))
    }

    /// Everything a place's coordinates row says, whichever of its label and
    /// value carries the figures.
    @MainActor
    func reading(of row: XCUIElement) -> String {
        "\(row.label) \(row.value as? String ?? "")"
    }
}

/// Up and to the left, clear of the sheet along the bottom.
nonisolated private enum PlaceMapPan {
    private static let startX = 0.5
    private static let startY = 0.2
    private static let endX = 0.3
    private static let endY = 0.1
    static let from = CGVector(dx: startX, dy: startY)
    static let to = CGVector(dx: endX, dy: endY)
    static let press: TimeInterval = 0.1
}
