//
//  ScreenshotUITests+TrailMaker.swift
//  OpenHikesUITests
//
//  App Store frame 06, the trail maker, in a file of its own because
//  `ScreenshotUITests.swift` is at the length the linter allows. An extension
//  rather than a class, so `Scripts/screenshots.sh` still reaches it by the
//  one suite name it runs.
//

import XCTest

extension ScreenshotUITests {
    /// Drawing a trail: the one frame in the set that shows the app *making*
    /// something rather than showing something, and the one that is somewhere
    /// else. Every other frame is of the Königssee, which a listing read in
    /// Colorado or Kraków takes for where the app works. This one plans the
    /// round of the Tre Cime di Lavaredo, in the Dolomites: four huts, and
    /// back to the first, numbered on OpenHikes Terrain.
    ///
    /// **A loop**, closed with *Back to Start*, because a route that returns
    /// to its start is what most day walks are and what the maker draws as
    /// one leg more.
    ///
    /// **Walking, not Hiking.** A Hiking leg follows the trail graph, which no
    /// launch under automation is given. Walking asks Apple Maps, and
    /// `--ui-test-live-maker` lets this one launch do so, and read the climb
    /// from the elevation squares as a hiker's launch does — see
    /// ``AppLaunchEnvironment/asksLiveMakerServices``. Apple's walking answer
    /// between these huts is the path the map draws between them.
    ///
    /// **The stops are searched for rather than pressed.** This frame used to
    /// press four points onto the map, and a press lands wherever a camera
    /// still settling puts it — measured at up to 0.28 of the screen away
    /// from the tap. A name lands on the place.
    ///
    /// The map is opened over the Tre Cime by `--ui-test-map-start`, so the
    /// search is answered near them and the launch needs no location: the
    /// walk is planned from home, and a location dot in the Dolomites would
    /// say otherwise.
    @MainActor
    func testCapturesDrawingATrail() {
        let app = launchApp(arguments: Self.arguments(for: .trailMaker, [
            "--ui-test-live-maker",
            "--ui-test-map-start=\(Self.treCime)",
        ]))
        XCTAssertTrue(
            element("trail-map", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the map should be up before anything is drawn on it"
        )
        showMap(of: .trailMaker, in: app)
        openTrailMaker(in: app)
        chooseWalking(in: app)

        for (index, stop) in Self.searchedStops.enumerated() {
            // Scrolled to rather than tapped where it stands, so *Add Stop*
            // is reached where the stops above it have pushed it out of
            // sight.
            scrollToTap(element(stop.row, in: app), in: app)
            pickSearchResult(stop, in: app)
            XCTAssertTrue(
                element("trail-draft-point-\(index + 1)", in: app)
                    .waitForExistence(timeout: UITestTimeout.navigation),
                "picking \(stop.title) should put point \(index + 1) down"
            )
        }
        scrollToTap(element("trail-draft-return", in: app), in: app)
        XCTAssertTrue(
            element("trail-draft-returns", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "Back to Start should close the route into a loop"
        )
        waitForTheWalkedRoute(in: app)
        showTheStops(in: app)
        capture(as: .trailMaker, of: app)
    }

    // MARK: - Support

    /// One stop of the drawn frame: which row opens its search, what is typed,
    /// and the suggestion that is tapped.
    private struct SearchedStop {
        /// The row whose tap opens the search this stop is picked in.
        let row: String
        /// What is typed. Plain ASCII, since typing an accent through the
        /// simulator's keyboard is one more thing that can go wrong for no
        /// gain.
        let query: String
        /// The suggestion's title, which is also what the stop is called.
        let title: String
    }

    /// The middle of the round, between the peaks and the Dreizinnenhütte,
    /// where the map opens: `--ui-test-map-start`'s latitude and longitude.
    private static let treCime = "46.6187,12.3023"

    /// Start, destination, then *Add Stop* twice, which appends: the round
    /// in the order it is walked, clockwise from the car park at Rifugio
    /// Auronzo, under the south faces to Rifugio Lavaredo, over the saddle to
    /// the Dreizinnenhütte and the view the walk is for, and back under the
    /// north faces by the Langalm, which Apple's map knows by its Italian
    /// name. Each title is how Apple's own entry for the place begins, and
    /// Apple's entry for Rifugio Lavaredo begins with its German name.
    private static let searchedStops = [
        SearchedStop(row: "trail-draft-open-start", query: "Rifugio Auronzo", title: "Rifugio Auronzo"),
        SearchedStop(row: "trail-draft-open-destination", query: "Rifugio Lavaredo", title: "Lavaredo Hütte"),
        SearchedStop(row: "trail-draft-add-stop", query: "Dreizinnenhutte", title: "Dreizinnenhütte"),
        SearchedStop(row: "trail-draft-add-stop", query: "Malga Langalm", title: "malga Grava Longa"),
    ]

    /// How long the walked route has to arrive in: an Apple directions
    /// answer for each leg, the maker's two-second settle, and the heights
    /// from the tile server.
    private static let walkedRouteTimeout: TimeInterval = 90

    /// Selects Walking, before the first stop so no leg is ever routed as a
    /// straight Hiking line first and then re-routed.
    ///
    /// Through ``tapUntilSelected(_:timeout:)``, because this is the second
    /// segmented picker whose first tap is lost in dark appearance. It was
    /// blamed on the location alert first; with no alert the dark pass still
    /// lost the tap on both attempts.
    @MainActor
    private func chooseWalking(in app: XCUIApplication) {
        let walking = app.segmentedControls["trail-draft-mode"].buttons["Walking"]
        XCTAssertTrue(walking.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(tapUntilSelected(walking), "the maker should switch to Walking")
    }

    /// Types a stop's name into the search sheet and taps the suggestion that
    /// is that place.
    ///
    /// Matched by how its label begins, which is its title: the completer
    /// answers "Rifugio Lavaredo" with the path to it and the saddle above
    /// it as well, further down. Not "Rifugio Locatelli" for the third stop,
    /// though Apple lists one by that name: it is an address in Auronzo, at
    /// the foot of the road, and the hut is listed under its German name.
    @MainActor
    private func pickSearchResult(_ stop: SearchedStop, in app: XCUIApplication) {
        let field = element("trail-stop-search-field", in: app)
        XCTAssertTrue(
            field.waitForExistence(timeout: UITestTimeout.navigation),
            "\(stop.row) should open the search sheet"
        )
        field.tap()
        dismissKeyboardTip(in: app)
        field.typeText(stop.query)
        let suggestion = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[cd] %@", stop.title)
        ).firstMatch
        XCTAssertTrue(
            suggestion.waitForExistence(timeout: UITestTimeout.existence),
            "the search should offer \(stop.title) for \"\(stop.query)\""
        )
        suggestion.tap()
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { !field.exists },
            "picking \(stop.title) should close the search"
        )
    }

    /// The keyboard's one-time *slide to type* card, which a simulator erased
    /// for every run shows on the first keyboard it raises — over the
    /// suggestions this frame is about to tap. A bounded wait for something
    /// that is usually absent, which is what ``UITestTimeout/brief`` is for.
    @MainActor
    private func dismissKeyboardTip(in app: XCUIApplication) {
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: UITestTimeout.brief) {
            tip.tap()
        }
    }

    /// Waits until every leg has come back from Apple, the way back to the
    /// start among them, and the climb has come back for that same line.
    ///
    /// Read in one condition rather than two waits, because the two undo each
    /// other: the maker drops a measured climb the instant its line moves, so
    /// a climb for the straight line can arrive while a leg is still being
    /// routed, and then vanish. Both at once is only true of the finished line.
    @MainActor
    private func waitForTheWalkedRoute(in app: XCUIApplication) {
        let header = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Route"))
            .firstMatch
        let climbSuffix = "of climb"
        let legs = (2...Self.searchedStops.count).map { element("trail-draft-point-\($0)", in: app) }
            + [element("trail-draft-returns", in: app)]
        let arrived = waitUntil(timeout: Self.walkedRouteTimeout) {
            let routed = legs.allSatisfy { leg in
                let value = leg.value as? String ?? ""
                return !value.contains("Finding a path…")
                    && !value.contains("No route found for this travel mode")
            }
            let climb = header.value as? String ?? ""
            return routed && climb.contains(climbSuffix) && !climb.contains("measuring the climb")
        }
        XCTAssertTrue(
            arrived,
            """
            the walked route and its climb should arrive — the header said \
            \(String(describing: header.value)), and the legs \
            \(legs.map { $0.value as? String ?? "" })
            """
        )
    }

    /// Brings the list back to its first stop, which closing the loop left
    /// scrolled to the rows at its foot, so the frame reads from the start of
    /// the walk down.
    @MainActor
    private func showTheStops(in app: XCUIApplication) {
        let first = element("trail-draft-point-1", in: app)
        XCTAssertTrue(
            scrollIntoView(first, in: app),
            "the list should come back to the route's first stop"
        )
    }
}
