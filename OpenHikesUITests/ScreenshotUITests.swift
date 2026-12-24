//
//  ScreenshotUITests.swift
//  OpenHikesUITests
//
//  The App Store screenshots, each of them the shipping screen, reached the way
//  a hiker reaches it. A frame that needed a code path of its own would be a
//  picture of something nobody can get to.
//
//  What each frame shows and is staged with is in `Screenshots/README.md`.
//  `Scripts/screenshots.sh` alone runs this class, because it sets up the
//  device, the status bar, the appearance, the photo library and the location
//  grant the frames assume.
//
//  **The waits are the assertions.** Each frame waits for something that is
//  only on the screen it is meant to be, because a run that shot the wrong
//  screen would hand over a folder of plausible pictures.
//

import CoreLocation
import XCTest

nonisolated final class ScreenshotUITests: XCTestCase {
    @MainActor private var resolvedDisplay: ScreenshotDisplay?

    /// How many times ``revealCommunityPins(in:atLeast:)`` measures and pans
    /// before giving up.
    private static let centeringPasses = 5

    /// How many community pins the nearby frame has to have on screen. One pin
    /// says a hike is here, and two that the list and the map are the same
    /// answer.
    private static let minimumVisiblePins = 2

    /// Where the walk's middle is aimed, as a share of the screen width.
    private static let heroRouteCenterX: CGFloat = 0.5

    /// And of its height. A little above the middle, for the callout over its
    /// pin: any lower and the walk's finish is among the map's buttons, any
    /// higher and the trailhead is under the status bar.
    private static let heroRouteCenter: CGFloat = 0.42
    /// Close enough to the middle to leave alone, as a share of the screen,
    /// since a drag is not exact to the pixel.
    private static let centeringTolerance: CGFloat = 0.012
    /// Where a map-panning drag starts: clear of the pins, the sheet and the
    /// map's controls.
    private static let dragAnchor = (dx: CGFloat(0.72), dy: CGFloat(0.30))
    /// Where the hero frame double-taps to zoom: on the lake, a fifth of the
    /// screen east of the walk's middle, because a tap on the drawn route opens
    /// its hike.
    private static let zoomTapPoint = CGVector(dx: heroRouteCenterX + 0.2, dy: heroRouteCenter)

    /// Long enough for a drag not to be taken for a tap, and for a map held
    /// that long at its end to stay where it was put.
    private static let dragPressDuration = 0.1
    /// How far a finger travels before MapKit takes it for a pan, in points:
    /// see ``panMap(_:from:to:)``.
    private static let panSlop: CGFloat = 10

    // MARK: - Frames

    /// Frame 08, the hike's own screen at its full height.
    ///
    /// Without `--ui-test-photo-library`, which would put a stand-in in place
    /// of the real library: see ``importDiscoveredPhotos(in:selecting:)``.
    @MainActor
    func testCapturesPhotosAlongTheTrail() throws {
        let app = launchApp(arguments: Self.arguments([
            "--ui-test-import-gpx=\(Self.routeFixture)",
            "--ui-test-weather",
            Self.routeHueArgument,
        ]))
        showMap(of: .photos, in: app)
        openHikeDetail(in: app, titled: Self.routeTitle)
        try importDiscoveredPhotos(in: app)
        // Beside the map the import leaves the panel scrolled to its
        // photographs. On the open iPhone Duo no tap on the chart moves its
        // tracker from there, and from the panel's top it does.
        if isPanelBesideTheMap(in: app) { positionLandscapeHikeHeader(in: app) }
        // On the alm, so that the readout over the chart names a height and a
        // distance and not the trailhead's.
        selectChartProgress(48, in: app)
        positionScreenshotGallery(in: app)
        capture(as: .photos, of: app)
    }

    /// Frame 03, the nearby list and its pins.
    ///
    /// The sheet stays at its middle detent: the *My Hikes | Community* picker
    /// is not there at the compact one, and
    /// ``revealCommunityPins(in:atLeast:)`` pans the pins into the band above
    /// it.
    ///
    /// The `showcase` database, because the lines in the suites' own are
    /// straight steps and squares, which look made up on a map of real paths:
    /// see `SeededCommunityShowcase.swift`.
    @MainActor
    func testCapturesNearbyTrails() {
        let app = makeApp(arguments: Self.arguments([
            "--ui-test-enable-location",
            "--ui-test-community=\(SeededCommunityScenario.showcase.rawValue)",
        ]))
        addLocationPermissionMonitor()
        setSimulatedLocation(Self.schoenau)
        defer { XCUIDevice.shared.location = nil }
        launch(app)
        showMap(of: .nearby, in: app)
        selectCommunityTab(in: app)
        let anyRow = app.descendants(matching: .any)
            .matching(identifier: "community-hike-row")
            .firstMatch
        XCTAssertTrue(
            awaitCommunityAnswer(anyRow, in: app),
            "the nearby search never answered with a row to photograph"
        )
        frameCommunityPins(in: app)
        revealCommunityPins(in: app, atLeast: Self.minimumVisiblePins)
        capture(as: .nearby, of: app)
    }

    /// Frame 05, *Map Modes* open over the walk. The four OpenHikes maps are
    /// the first four cards, as many as the 6.9" phone's row shows. See
    /// ``showRouteUnderMapModes(in:)`` for how the walk is kept in sight.
    @MainActor
    func testCapturesChoosingTheMap() {
        let app = launchApp(arguments: Self.arguments([
            "--ui-test-import-gpx=\(Self.routeFixture)",
            Self.routeHueArgument,
            Self.hikingRoutesArgument,
        ]))
        showMap(of: .mapModes, in: app)
        openHikeDetail(in: app, titled: Self.routeTitle)
        showRouteUnderMapModes(in: app)
        capture(as: .mapModes, of: app)
    }

    /// Frame 09, the weather sheet as the badge opens it.
    @MainActor
    func testCapturesTheWeather() {
        let app = launchApp(arguments: Self.arguments([
            "--ui-test-import-gpx=\(Self.routeFixture)",
            "--ui-test-weather",
            Self.routeHueArgument,
        ]))
        showMap(of: .weather, in: app)
        openHikeDetail(in: app, titled: Self.routeTitle)
        let badge = element("weather-badge", in: app)
        XCTAssertTrue(
            badge.waitForExistence(timeout: UITestTimeout.trace),
            "the map should carry the weather badge"
        )
        badge.tap()
        XCTAssertTrue(
            element("weather-detail-conditions", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the badge should open the weather sheet on the current conditions"
        )
        XCTAssertTrue(
            element("weather-detail-hourly", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "and the next hours under them"
        )
        settleScreenshotScreen(in: app, until: "the weather sheet should come to rest")
        capture(as: .weather, of: app)
    }
}

/// The gestures and lookups the frames are built from.
extension ScreenshotUITests {
    // MARK: - Support

    // Out of the class body, because `test_case_accessibility` would have these
    // private there, and the frames in the other files use them.

    /// The frames by the names `Scripts/screenshots.sh` lifts them out of the
    /// `.xcresult` under. The numbers are the listing's order, because App
    /// Store Connect orders screenshots as they are uploaded.
    enum Frame: String {
        case terrain = "01-the-trail-in-3d"
        case recording = "02-recording-a-hike"
        case nearby = "03-nearby-trails"
        case following = "04-following-the-trail"
        case mapModes = "05-choose-your-map"
        case trailMaker = "06-draw-your-own-trail"
        case offlineMaps = "07-download-a-country"
        case photos = "08-the-hike-and-its-photos"
        case weather = "09-the-weather"
        case share = "10-share-a-hike"
    }

    /// What every frame launches with: the sheet at its middle detent, and the
    /// maps from the tile server.
    static func arguments(_ own: [String]) -> [String] {
        ["--ui-test-expanded-sheet", tileServerArgument] + own
    }

    /// Chooses `frame`'s map on *Map Modes*. Nothing to do on OpenHikes Dark,
    /// which every launch here starts on: the set is shot in dark appearance,
    /// and the map suits the phone until one is chosen.
    @MainActor
    func showMap(of frame: Frame, in app: XCUIApplication) {
        guard frame.map != .dark else { return }
        selectMap(frame.map.rawValue, in: app)
    }

    /// *The route* in `Screenshots/README.md` has what it is.
    static let routeFixture = "KoenigsseeRinnkendlsteig"
    /// The fixture's `<trk><name>`, which `GPXImport` titles the hike with.
    static let routeTitle = "Königssee – Kühroint – Rinnkendlsteig – St. Bartholomä"

    /// One hue for the walk in every frame: indigo, which none of the route's
    /// steepness colors come near. See
    /// `AppLaunchEnvironment.Configuration.routeHue`.
    static let routeHueArgument = "--ui-test-route-hue=0.68"

    /// See `AppLaunchEnvironment.Configuration.asksTileServer`. Without it no
    /// OpenHikes map is drawn from its own tiles.
    static let tileServerArgument = "--ui-test-tile-server"

    /// See `AppLaunchEnvironment.Configuration.asksHikingRoutes`. Without it no
    /// test launch draws a route, whatever *Map Modes* has selected.
    static let hikingRoutesArgument = "--ui-test-hiking-routes"

    /// The middle of Schönau am Königssee, beside the landing at the foot of
    /// the walk.
    static let schoenau = CLLocationCoordinate2D(latitude: 47.592975, longitude: 12.987199)

    /// Which of the stamped photographs the hero pins to its map. They are
    /// spaced evenly along the walk, so all eight would stand as one column of
    /// markers over the line. Four leave it showing, and still reach from end
    /// to end, which the framing needs: the pins are the only part of the route
    /// XCUITest can measure.
    static let pinnedPhotoIndexes = [0, 2, 5, 7]

    /// Whether `Scripts/screenshots.sh` seeded this simulator's photo library
    /// and granted access to it, which only the script can say:
    /// `Screenshots/Stamped` is not in the repository.
    ///
    /// The frames that need the library skip without it. They would fail on any
    /// other machine, and one that passed without its photographs would no
    /// longer be checked.
    ///
    /// xcodebuild strips its own `TEST_RUNNER_` prefix and hands the rest of
    /// the name to the runner.
    static var hasStampedLibrary: Bool {
        ProcessInfo.processInfo.environment["OPENHIKES_STAMPED_LIBRARY"] == "1"
    }

    static let noStampedLibrary = """
        No stamped photo library on this simulator. These frames import \
        photographs through the real library, which \
        Scripts/screenshots.sh seeds from Screenshots/Stamped before it runs \
        them — a directory the repository does not carry. Run them through \
        that script rather than on their own.
        """

    /// Attaches the stamped library photographs to the open hike, through the
    /// real discovery sheet. Not with `--ui-test-seed-photos`, which draws
    /// shapes on a flat color.
    @MainActor
    func importDiscoveredPhotos(
        in app: XCUIApplication,
        selecting indexes: [Int] = []
    ) throws {
        try XCTSkipUnless(Self.hasStampedLibrary, Self.noStampedLibrary)
        let discover = element("photo-discovery-button", in: app)
        XCTAssertTrue(
            scrollIntoView(discover, in: app),
            "a hike with a timed route should offer to look for photos of it"
        )
        discover.tap()

        let grid = element("photo-discovery-grid", in: app)
        XCTAssertTrue(
            grid.waitForExistence(timeout: UITestTimeout.trace),
            "the stamped photographs should be offered for review — check that "
                + "Scripts/screenshots.sh added them and granted photo access"
        )
        XCTAssertTrue(
            element("discovered-photo-0", in: app).exists,
            "and each of them should be a reviewable tile"
        )
        // Empty means what the sheet has selected already, which is all of
        // them.
        if !indexes.isEmpty {
            // The sheet opens with everything selected, so a few are reached by
            // clearing and picking them, which means the same however many
            // photographs the library has.
            element("photo-discovery-select-all-button", in: app).tap()
            for index in indexes {
                let tile = element("discovered-photo-\(index)", in: app)
                XCTAssertTrue(
                    tile.waitForExistence(timeout: UITestTimeout.existence),
                    "photo \(index) should be among the matches"
                )
                tile.tap()
            }
        }
        element("photo-discovery-add-button", in: app).tap()

        // The sheet dismisses itself only once nothing is left to import, so
        // taking four of eight leaves it standing over the *Zoom* button the
        // hero frame needs.
        if !indexes.isEmpty {
            let done = element("photo-discovery-done-button", in: app)
            XCTAssertTrue(
                done.waitForExistence(timeout: UITestTimeout.navigation),
                "a partial import should leave the sheet up, with a way out"
            )
            done.tap()
        }

        XCTAssertTrue(
            element("hike-photo-strip", in: app)
                .waitForExistence(timeout: UITestTimeout.trace),
            "adding the matches should file them into the hike's gallery"
        )
    }

    /// Pans the map until at least `atLeast` community pins stand in the open
    /// map: see ``openMapArea(in:)``.
    ///
    /// A loop, because each pan changes which annotations MapKit has views for,
    /// and with them the box the next pass measures.
    @MainActor
    private func revealCommunityPins(in app: XCUIApplication, atLeast minimum: Int) {
        for _ in 0..<Self.centeringPasses {
            if visibleCommunityPins(in: app).count >= minimum { return }
            centerCommunityPins(in: app)
        }
        if visibleCommunityPins(in: app).count >= minimum { return }
        let total = app.descendants(matching: .any)
            .matching(identifier: "community-hike-pin")
            .allElementsBoundByIndex
        XCTFail(
            "the map never showed \(minimum) community pins clear of the sheet or the panel"
                + " — \(visibleCommunityPins(in: app).count) of"
                + " \(total.count) pin(s) were in the picture"
        )
    }

    /// How much ground the nearby frame's open map has to show, in square
    /// kilometres, before it stops stepping out from where the map opens: from
    /// Schönau to the end of the lake, the scale both walks read at.
    ///
    /// Ground and not a count of steps, because a display with more points
    /// draws the same ground closer. Measured: one step takes the 6.9" phone to
    /// 33 km² and an upright iPad to 40, and one more on the phone leaves the
    /// lines too thin.
    static let nearbyGround = 15.0
    /// The most steps out it takes, on any display.
    static let nearbyZoomOutLimit = 3

    /// The walks the nearby frame centers on, by their titles in the `showcase`
    /// database. Its waymarked routes are pinned kilometres off to the west and
    /// the south-east, and framing all four puts the northmost pin under
    /// *Search this area*.
    static let nearbyWalkTitles = ["Kührointalm and Back", "Malerwinkel Loop"]

    /// Zooms the map out around a community pin with MapKit's two-finger tap,
    /// and pans the published walks' pins into the middle of the open map.
    ///
    /// On a pin, because the middle of the map element is under the sheet,
    /// where a gesture made on the element would land. The tap reaches the map
    /// through the pin, and selects nothing. A tap and not a pinch, for the
    /// reason ``zoomMapInOneStep(in:)`` gives.
    ///
    /// Not on an open iPhone Duo: XCUITest measures a two-finger gesture
    /// against the main screen's windows too, and there that is the folded-away
    /// cover display, which leaves the pins too little room for two fingers.
    /// The inner display shows enough ground without the step.
    @MainActor
    func frameCommunityPins(in app: XCUIApplication) {
        let zoomOutLimit = screenshotDisplay(in: app).screen == XCUIScreen.main ? Self.nearbyZoomOutLimit : 0
        for _ in 0..<zoomOutLimit {
            guard let ground = openMapGround(in: app), ground < Self.nearbyGround,
                  let pin = visibleCommunityPins(in: app).first else { break }
            pin.twoFingerTap()
        }
        // Once: a second pass would be a few points, short enough for the map
        // to take as a tap, and a tap on a line opens that hike.
        centerCommunityPins(in: app, titled: Self.nearbyWalkTitles)
    }

    /// Pans the map so that the community pins, or the ones with `titles`, sit
    /// in the middle of the open map and not of the screen, part of which is
    /// sheet or panel.
    @MainActor
    private func centerCommunityPins(in app: XCUIApplication, titled titles: [String] = []) {
        let map = mapElement(in: app)
        let window = windowFrame(of: app)
        let area = openMapArea(in: app)
        let pins = app.descendants(matching: .any)
            .matching(identifier: "community-hike-pin")
            .allElementsBoundByIndex
            .filter { pin in titles.isEmpty || titles.contains { pin.label.hasSuffix($0) } }
        guard let bounds = Self.bounds(of: pins), window.height > 0, area.height > 0 else { return }

        let dx = (area.midX - bounds.midX) / window.width
        let dy = (area.midY - bounds.midY) / window.height
        guard abs(dx) > Self.centeringTolerance || abs(dy) > Self.centeringTolerance else { return }

        // In the open map too: a drag that starts on the sheet drags the sheet.
        let anchor = CGPoint(x: area.minX + area.width * 0.75, y: area.minY + area.height * 0.6)
        let margin = CGSize(width: window.width * 0.05, height: window.height * 0.05)
        let landing = CGPoint(
            x: min(max(anchor.x + dx * window.width, area.minX + margin.width), area.maxX - margin.width),
            y: min(max(anchor.y + dy * window.height, area.minY + margin.height), area.maxY - window.height * 0.02)
        )
        panMap(map, from: anchor, to: landing)
    }

    /// The community pins on screen in the open map. `exists` does not say so:
    /// an annotation scrolled off the map or behind the sheet is in the tree.
    @MainActor
    private func visibleCommunityPins(in app: XCUIApplication) -> [XCUIElement] {
        let area = openMapArea(in: app)
        return app.descendants(matching: .any)
            .matching(identifier: "community-hike-pin")
            .allElementsBoundByIndex
            .filter { pin in
                let frame = pin.frame
                return frame.minX > area.minX && frame.maxX < area.maxX
                    && frame.minY > area.minY && frame.maxY < area.maxY
            }
    }

    /// The part of the window where the map shows with nothing over it: beside
    /// the side panel in a window with room for one, and above the sheet
    /// otherwise.
    ///
    /// A sheet that cannot be found leaves the whole window open. The `.frame`
    /// of a missing element would make the open map a strip of no height, which
    /// looks like a map with no pins.
    @MainActor
    func openMapArea(in app: XCUIApplication) -> CGRect {
        let window = windowFrame(of: app)
        let panel = element("map-side-panel", in: app)
        if panel.exists, panel.frame.width > 0 {
            let panelEdge = panel.frame.maxX
            return CGRect(x: panelEdge, y: window.minY, width: window.maxX - panelEdge, height: window.height)
        }
        let sheet = element("map-sheet", in: app)
        let sheetTop = sheet.exists && sheet.frame.height > 0 ? sheet.frame.minY : window.maxY
        return CGRect(x: window.minX, y: window.minY, width: window.width, height: sheetTop - window.minY)
    }

    /// Whether the sheet's contents stand beside the map as a panel, as on the
    /// open iPhone Duo and an iPad.
    @MainActor
    func isPanelBesideTheMap(in app: XCUIApplication) -> Bool {
        element("map-side-panel", in: app).exists
    }

    /// Pans the map by the vector from `start` to `end`, both in the window,
    /// and leaves it there.
    ///
    /// - A map let go of at speed coasts on, by as much as 60% past its aim. So
    ///   the drag is slow, and held before it lets go.
    /// - MapKit spends the first ``panSlop`` points of a drag telling it from a
    ///   tap, and moves the map by the rest. So the finger goes down that far
    ///   behind `start`.
    @MainActor
    func panMap(_ map: XCUIElement, from start: CGPoint, to end: CGPoint) {
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 0 else { return }
        let runUp = CGPoint(
            x: start.x - (end.x - start.x) / length * Self.panSlop,
            y: start.y - (end.y - start.y) / length * Self.panSlop
        )
        coordinate(at: runUp, on: map).press(
            forDuration: Self.dragPressDuration,
            thenDragTo: coordinate(at: end, on: map),
            withVelocity: .slow,
            thenHoldForDuration: Self.dragPressDuration
        )
    }

    /// `point`, in the window, as a coordinate of `element`: absolute, where a
    /// normalized offset is a share of the element's size.
    @MainActor
    func coordinate(at point: CGPoint, on element: XCUIElement) -> XCUICoordinate {
        let frame = element.frame
        return element.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - frame.minX, dy: point.y - frame.minY))
    }

    /// The box `pins` occupy, without the ones that are not anywhere. XCUITest
    /// reports an annotation well off screen as a zero rect at the origin, and
    /// one of those would draw the box up into the top-left corner.
    @MainActor
    static func bounds(of pins: [XCUIElement]) -> CGRect? {
        let real = pins.map(\.frame).filter { $0.width > 0 && $0.height > 0 }
        guard let first = real.first else { return nil }
        return real.dropFirst().reduce(first) { $0.union($1) }
    }

    /// The map itself, for the gestures that frame it and for its frame and
    /// camera.
    @MainActor
    func mapElement(in app: XCUIApplication) -> XCUIElement {
        let map = app.maps.firstMatch
        XCTAssertTrue(
            map.waitForExistence(timeout: UITestTimeout.navigation),
            "the map should be on screen"
        )
        return map
    }

    /// Zooms the map in by one step, with MapKit's own double tap.
    ///
    /// Never `XCUIElement.pinch`: MapKit reads a little rotation out of a
    /// pinch, and a few degrees off north a walk six kilometres from north to
    /// south and under two wide fits the frame at no zoom.
    @MainActor
    private func zoomMapInOneStep(in app: XCUIApplication) {
        mapElement(in: app).coordinate(withNormalizedOffset: Self.zoomTapPoint).doubleTap()
        XCTAssertFalse(
            screenshotCompass(in: app).waitForExistence(timeout: UITestTimeout.brief),
            "zooming should leave the map north-up — MapKit shows its compass only when it is not"
        )
    }

    /// Frames the whole route in the open map, with the sheet out of its way
    /// and the photo pins along it: what the hero is tilted from.
    @MainActor
    func showWholeRouteOnTheMap(in app: XCUIApplication) {
        let zoom = app.buttons["Zoom"]
        XCTAssertTrue(
            scrollIntoView(zoom, in: app),
            "the detail screen should offer to frame the whole route"
        )
        zoom.tap()
        collapseSheet(in: app)
        XCTAssertTrue(
            element("photo-pin", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "an anchored photograph should stand on the map where it was taken"
        )
        expandRouteIntoTheFreedSpace(in: app)
    }

    /// Frames the route again, in the space that lowering the sheet has freed.
    /// The app fits a route above a sheet at its middle detent, wherever the
    /// sheet is (`MapCoordinator+RouteFitting.swift`), so *Zoom* leaves it a
    /// quarter of the screen.
    ///
    /// Pan, zoom, pan. A zoom doubles every distance from the point it is
    /// anchored on, so zooming first would drive the line off the top edge.
    ///
    /// Beside the map there is nothing to expand into: *Zoom* already fits the
    /// route to the whole open map there, and one more step would push its ends
    /// off it.
    @MainActor
    private func expandRouteIntoTheFreedSpace(in app: XCUIApplication) {
        if isPanelBesideTheMap(in: app) {
            positionLandscapeHikeHeader(in: app)
            return
        }
        centerPhotoPins(in: app)
        zoomMapInOneStep(in: app)
        // The second pass spends no gesture inside ``centeringTolerance``.
        centerPhotoPins(in: app)
        centerPhotoPins(in: app)
    }

    /// The hike's photo pins, top to bottom.
    @MainActor
    func photoPins(in app: XCUIApplication) -> [XCUIElement] {
        app.descendants(matching: .any)
            .matching(identifier: "photo-pin")
            .allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Pans the map so that the photo pins, the only part of the route XCUITest
    /// can measure, sit in the middle of it.
    ///
    /// The drag starts on empty map: a press that begins on a pin drags its
    /// callout and not the map.
    @MainActor
    private func centerPhotoPins(in app: XCUIApplication) {
        let map = mapElement(in: app)
        guard let bounds = Self.bounds(of: photoPins(in: app)) else { return }
        let screen = windowFrame(of: app)
        guard screen.width > 0, screen.height > 0 else { return }

        let dx = Self.heroRouteCenterX - bounds.midX / screen.width
        let dy = Self.heroRouteCenter - bounds.midY / screen.height
        guard abs(dx) > Self.centeringTolerance || abs(dy) > Self.centeringTolerance else { return }

        let anchor = CGPoint(x: screen.width * Self.dragAnchor.dx, y: screen.height * Self.dragAnchor.dy)
        let landing = CGPoint(
            x: screen.width * min(max(Self.dragAnchor.dx + dx, 0.05), 0.95),
            y: screen.height * min(max(Self.dragAnchor.dy + dy, 0.05), 0.7)
        )
        panMap(map, from: anchor, to: landing)
    }

    /// Drags the sheet down to its compact detent and waits for it to land.
    /// Nothing to do beside the map, where the panel has no detents.
    @MainActor
    func collapseSheet(in app: XCUIApplication) {
        if isPanelBesideTheMap(in: app) { return }
        dragSheet(to: .compact, in: app, by: screenshotSheetGrabber(in: app))
    }

    /// Attaches the screen `app` is on to the result bundle, under `frame`'s
    /// name. Not `app.screenshot()`, which is clipped to the app's frame and
    /// loses the status bar.
    @MainActor
    func capture(as frame: Frame, of app: XCUIApplication) {
        // Every frame with a map in it waits for its tiles here, as strictly as
        // its map allows. The tilted frame's last move leaves its map settled:
        // see `drawMapBackFromItsFarEdge(in:)`. *Map Modes* and the weather
        // wait for their whole screen, and the other two show no map.
        switch frame {
        case .nearby:
            settleScreenshotMapTiles(in: app, on: frame.map, rejectSmallLoadingPatches: true)
        case .recording:
            settleScreenshotMapTiles(in: app, on: frame.map, requireTerrain: true)
        case .following, .trailMaker, .offlineMaps:
            settleScreenshotMapTiles(in: app, on: frame.map)
        case .terrain, .photos, .mapModes, .weather, .share:
            break
        }
        attachScreenshotEvidence(named: frame.rawValue, in: app)
    }

    /// The screen whose size is the app's window's. On an iPhone Duo
    /// `XCUIScreen.main` is the cover display whether the device is closed or
    /// open, so a frame shot from it with the device open is black. The window
    /// is measured for the reason ``windowFrame(of:)`` gives.
    @MainActor
    func screenshotDisplay(in app: XCUIApplication) -> ScreenshotDisplay {
        let window = app.windows.firstMatch
        let size = window.exists ? window.frame.size : app.frame.size
        if let resolvedDisplay, resolvedDisplay.windowSize == size { return resolvedDisplay }
        for screen in XCUIScreen.screens {
            let image = screen.screenshot().image
            if abs(image.size.width - size.width) <= 1, abs(image.size.height - size.height) <= 1 {
                let display = ScreenshotDisplay(screen: screen, image: image, windowSize: size)
                resolvedDisplay = display
                return display
            }
        }
        let display = ScreenshotDisplay(screen: .main, image: XCUIScreen.main.screenshot().image, windowSize: size)
        resolvedDisplay = display
        return display
    }
}
