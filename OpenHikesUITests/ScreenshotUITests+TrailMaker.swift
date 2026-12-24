//
//  ScreenshotUITests+TrailMaker.swift
//  OpenHikesUITests
//
//  App Store frame 06, the trail maker.
//

import XCTest

extension ScreenshotUITests {
    /// A route round the Tre Cime di Lavaredo: four huts, and back to the first
    /// with *Back to Start*. Somewhere else than the other frames, so that the
    /// listing does not say the app works at the Königssee alone.
    ///
    /// **Walking, not Hiking.** A Hiking leg follows the trail graph, which no
    /// launch under automation is given. Walking asks Apple Maps, which
    /// `--ui-test-live-maker` lets this launch do: see
    /// ``AppLaunchEnvironment/Configuration/asksLiveMakerServices``.
    ///
    /// **The stops are searched for and not pressed.** A press lands wherever a
    /// camera still settling puts it, up to 0.28 of the screen from the tap.
    /// `--ui-test-map-start` opens the map over the peaks, so the search is
    /// answered near them with no location.
    @MainActor
    func testCapturesDrawingATrail() {
        let app = launchApp(arguments: Self.arguments([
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
            // Scrolled to, because the stops above it push *Add Stop* out of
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

    /// One stop of the route.
    private struct SearchedStop {
        /// The row whose tap opens the search this stop is picked in.
        let row: String
        /// What is typed. Plain ASCII, because an accent through the
        /// simulator's keyboard is one more thing to go wrong.
        let query: String
        /// The suggestion's title, which is also what the stop is called.
        let title: String
    }

    /// The middle of the round, where the map opens: `--ui-test-map-start`'s
    /// latitude and longitude.
    private static let treCime = "46.6187,12.3023"

    /// The round in the order it is walked, clockwise from the car park at
    /// Rifugio Auronzo. Each title is how Apple's own entry for the place
    /// begins, which for Rifugio Lavaredo is its German name and for the
    /// Langalm its Italian one.
    private static let searchedStops = [
        SearchedStop(row: "trail-draft-open-start", query: "Rifugio Auronzo", title: "Rifugio Auronzo"),
        SearchedStop(row: "trail-draft-open-destination", query: "Rifugio Lavaredo", title: "Lavaredo Hütte"),
        SearchedStop(row: "trail-draft-add-stop", query: "Dreizinnenhutte", title: "Dreizinnenhütte"),
        SearchedStop(row: "trail-draft-add-stop", query: "Malga Langalm", title: "malga Grava Longa"),
    ]

    /// How long the walked route has to arrive in: an Apple directions answer
    /// for each leg, the maker's two-second settle, and the heights from the
    /// tile server.
    private static let walkedRouteTimeout: TimeInterval = 90

    /// Selects Walking, before the first stop, so that no leg is routed as
    /// Hiking first. A first tap here is lost in dark appearance: see
    /// ``tapUntilSelected(_:timeout:)``.
    @MainActor
    private func chooseWalking(in app: XCUIApplication) {
        let walking = app.segmentedControls["trail-draft-mode"].buttons["Walking"]
        XCTAssertTrue(walking.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(tapUntilSelected(walking), "the maker should switch to Walking")
    }

    /// Types a stop's name into the search sheet and taps the suggestion that
    /// is that place.
    ///
    /// Matched by how its label begins, which is its title: "Rifugio Lavaredo"
    /// is also answered with the path to it and the saddle above it. The third
    /// stop is not searched as "Rifugio Locatelli", which Apple lists as an
    /// address in Auronzo, at the foot of the road.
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

    /// The keyboard's one-time *slide to type* card, which a freshly erased
    /// simulator shows over the suggestions on the first keyboard it raises.
    @MainActor
    private func dismissKeyboardTip(in app: XCUIApplication) {
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: UITestTimeout.brief) {
            tip.tap()
        }
    }

    /// Waits until every leg has come back from Apple, the way back to the
    /// start among them, and the climb for that same line.
    ///
    /// One condition and not two waits: the maker drops a measured climb the
    /// instant its line moves, so a climb for the straight line can arrive
    /// while a leg is still being routed, and then vanish.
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

    /// Brings the list back to its first stop: closing the loop leaves it
    /// scrolled to its foot.
    @MainActor
    private func showTheStops(in app: XCUIApplication) {
        let first = element("trail-draft-point-1", in: app)
        XCTAssertTrue(
            scrollIntoView(first, in: app),
            "the list should come back to the route's first stop"
        )
    }
}
