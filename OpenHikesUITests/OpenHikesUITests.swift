//
//  OpenHikesUITests.swift
//  OpenHikesUITests
//
//  The map, the sheet and a hike's own screen, driven the way someone browsing
//  their walks drives them.
//

import CoreLocation
import XCTest

nonisolated final class OpenHikesUITests: XCTestCase {
    @MainActor
    func testLaunchesMapAndOpensSettings() {
        let app = launchApp()

        XCTAssertTrue(
            element("trail-map", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertTrue(
            element("map-search", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation)
        )

        element("settings-button", in: app).tap()
        XCTAssertTrue(
            app.navigationBars["Settings"]
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertTrue(
            element("settings-screen", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
        app.buttons["settings-close"].tap()
    }

    @MainActor
    func testImportsBundledGPXAndOpensItsDetails() {
        let app = launchApp(
            arguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )

        openHikeDetail(in: app)
    }

    /// A `.fileImporter` attached beside a sheet that is never dismissed is
    /// never presented, and says nothing about it: the button simply does
    /// nothing. So the importer hangs off the sheet's contents.
    @MainActor
    func testOpensAndClosesTheGPXImporterOverTheSheet() {
        let app = launchApp(arguments: ["--ui-test-expanded-sheet"])

        let importButton = element("import-gpx-button", in: app)
        XCTAssertTrue(
            importButton.waitForExistence(timeout: UITestTimeout.navigation)
        )
        importButton.tap()

        // The document browser is another process, so only that it came up, and
        // that leaving it puts the app back, is asserted.
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(
            cancel.waitForExistence(timeout: UITestTimeout.existence),
            "tapping Import GPX should present the document picker"
        )

        cancel.tap()
        XCTAssertTrue(
            element("map-sheet", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation),
            "dismissing the importer must leave the app's sheet standing"
        )
        XCTAssertTrue(
            element("import-gpx-button", in: app).exists,
            "and the sheet must still be the one that offers its own controls"
        )
    }

    /// Deleting a hike removes the row, clears the selection so the map stops
    /// drawing the trail, and takes the hike's screen away so that nothing is
    /// left writing to a detached model.
    @MainActor
    func testDeletingAHikeClearsItsScreenAndItsRow() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )

        openHikeDetail(in: app)
        popScreen(in: app)

        let row = awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        XCTAssertTrue(
            waitUntilSelected(row),
            "opening a hike should leave it the selected one"
        )

        row.swipeLeft()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(
            delete.waitForExistence(timeout: UITestTimeout.navigation),
            "swiping a row should reveal its delete action"
        )
        delete.tap()
        // The swipe is an offer. A hike's photographs have no second copy, so
        // the deletion is behind a question.
        confirmDestructive(
            "Delete Hike",
            in: app,
            failureMessage: "deleting a hike should ask before taking its route and photographs"
        )

        XCTAssertTrue(
            row.waitForNonExistence(timeout: UITestTimeout.existence),
            "a deleted hike's row should leave the list"
        )
        XCTAssertFalse(
            app.navigationBars[UITestFixture.importedHikeTitle].exists,
            "deleting the selected hike must not leave its detail view pushed"
        )
    }

    /// A rename reaches the row as well as the screen it was typed on: the row
    /// reads the title through its own combined label.
    @MainActor
    func testRenamingAHikeUpdatesItsRow() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )

        openHikeDetail(in: app)
        scrollToTap(app.buttons["Rename hike"], in: app, attempts: 12)

        let field = element("hike-title-field", in: app)
        XCTAssertTrue(
            field.waitForExistence(timeout: UITestTimeout.navigation),
            "the rename button should swap the title for a field"
        )
        field.tap()
        // The field opens holding the current title, so the new name has to
        // replace it.
        XCTAssertTrue(
            replaceText(of: field, with: Self.renamedHikeName),
            "the field should hold the new name and nothing of the old one, "
                + "said \"\(field.value as? String ?? "")\""
        )
        // The return key: this screen has no keyboard toolbar.
        submitKeyboardEdit(in: app)

        XCTAssertTrue(
            app.navigationBars[Self.renamedHikeName]
                .waitForExistence(timeout: UITestTimeout.navigation),
            "committing the edit should retitle the screen"
        )

        popScreen(in: app)
        awaitHikeRow(titled: Self.renamedHikeName, in: app)
        XCTAssertFalse(
            hikeRow(titled: UITestFixture.importedHikeTitle, in: app).exists,
            "the old name should not be left behind in the list"
        )
    }

    /// Search narrows the hiker's own hikes before it asks MapKit anything. The
    /// field is a plain `TextField` and not `.searchable`, so the filtering,
    /// the order of the sections and the clear button are all the app's.
    @MainActor
    func testSearchFiltersOwnHikesAndClearingRestoresTheList() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )

        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)

        let search = element("map-search", in: app)
        XCTAssertTrue(
            search.waitForExistence(timeout: UITestTimeout.navigation)
        )
        search.tap()
        search.typeText(Self.searchTerm)

        XCTAssertTrue(
            app.staticTexts["Your Hikes"]
                .waitForExistence(timeout: UITestTimeout.existence),
            "a matching hike should be offered above any map suggestion"
        )
        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)

        let clear = element("clear-search-button", in: app)
        XCTAssertTrue(clear.exists, "a non-empty query should offer a way out")
        clear.tap()

        XCTAssertTrue(
            app.staticTexts["Your Hikes"].waitForNonExistence(timeout: UITestTimeout.existence),
            "clearing the search should put its results away"
        )
        awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
    }

    /// The swatches draw no text, and each has an identifier of its own:
    /// SwiftUI pushes a container's identifier down onto every descendant,
    /// which would leave all five answering to one name.
    @MainActor
    func testPicksARouteLinePattern() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )

        openHikeDetail(in: app)
        openRouteStyle(in: app)

        let directional = element("route-pattern-directional", in: app)
        let dotted = element("route-pattern-dotted", in: app)
        let caption = element("route-pattern-caption", in: app)
        XCTAssertTrue(
            directional.waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertTrue(
            directional.isSelected,
            "a hike starts on the line-with-arrows it has always been drawn as"
        )
        XCTAssertEqual(
            caption.value as? String,
            "Arrows",
            "the caption should name the style the hike is drawn in"
        )

        scrollToTap(dotted, in: app)
        XCTAssertTrue(
            waitUntilSelected(dotted),
            "tapping a swatch should move the selection to it"
        )
        XCTAssertFalse(directional.isSelected)
        // The caption says the choice too, for a route tint too pale for its
        // selection border to show.
        XCTAssertTrue(
            waitUntil { caption.value as? String == "Dotted" },
            "the caption should follow the selection, said "
                + "\"\(caption.value as? String ?? "")\""
        )
    }

    /// The Surface and Difficulty sections are drawn only once OpenStreetMap
    /// has answered for a route, which `--ui-test-trail-graph` stands in for.
    /// The bars carry their shares as spoken values.
    @MainActor
    func testShowsSurfaceAndDifficultyForAMatchedRoute() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-trail-graph="
                    + UITestTrailTagFixture.trailGraphName,
            ]
        )

        openHikeDetail(in: app)

        // Both sections appear only once the analysis finishes, so this keeps
        // looking rather than waiting in place.
        let surface = element("surface-bar", in: app)
        XCTAssertTrue(
            scrollUntilVisible(surface, in: app, timeout: Self.analysisTimeout),
            "a route matched against tagged ways should report its surfaces"
        )
        XCTAssertTrue(
            (surface.value as? String)?
                .contains(UITestTrailTagFixture.spokenSurface) ?? false,
            "the surface bar should speak the shares it draws"
        )

        let difficulty = element("difficulty-bar", in: app)
        XCTAssertTrue(
            scrollUntilVisible(difficulty, in: app, timeout: Self.analysisTimeout)
        )
        XCTAssertTrue(
            (difficulty.value as? String)?
                .contains(UITestTrailTagFixture.spokenDifficulty) ?? false,
            "the difficulty bar should speak its SAC grades"
        )
    }

    /// The weather badge, and the sheet it opens. The forecast is a stub,
    /// because WeatherKit needs a network and an entitlement; the badge and its
    /// spoken value are the app's.
    ///
    /// The wind is the panel to assert, because the app puts it into words
    /// itself. Its compass point and not its speed, whose unit is regional: the
    /// fixture's bearing is 315°, which is always "NW".
    @MainActor
    func testTheWeatherBadgeOpensTheWholeReading() {
        let app = launchApp(arguments: ["--ui-test-weather"])

        let badge = element("weather-badge", in: app)
        XCTAssertTrue(
            badge.waitForExistence(timeout: UITestTimeout.existence),
            "a forecast should be drawn over the map"
        )
        XCTAssertEqual(badge.label, "Current weather")
        let spoken = badge.value as? String
        XCTAssertTrue(
            spoken?.contains(Self.stubbedWeatherCondition) ?? false,
            "the badge should speak the condition beside its temperature"
        )
        XCTAssertTrue(
            spoken?.contains(Self.stubbedWeatherUnit) ?? false,
            "and should spell the unit out rather than leaving a bare number"
        )

        badge.tap()
        let conditions = element("weather-detail-conditions", in: app)
        XCTAssertTrue(
            conditions.waitForExistence(timeout: UITestTimeout.existence),
            "tapping the badge should open the reading it came from"
        )
        let wind = element("weather-detail-wind", in: app)
        XCTAssertTrue(
            wind.waitForExistence(timeout: UITestTimeout.existence),
            "the sheet should carry the rest of the reading, not repeat the badge"
        )
        XCTAssertEqual(wind.label, "Wind")
        XCTAssertTrue(
            (wind.value as? String)?.contains("NW") ?? false,
            "the wind should say which way it is coming from"
        )

        // Scrolled to: a warning's panel goes in above the days.
        let firstDay = element("weather-detail-day", in: app)
        XCTAssertTrue(
            scrollIntoView(firstDay, in: app),
            "the sheet should carry a daily forecast below the reading"
        )
        XCTAssertEqual(
            firstDay.label,
            "Today",
            "the strip keeps the day in progress, and names it rather than dating it"
        )
        XCTAssertTrue(
            (firstDay.value as? String)?.contains("High") ?? false,
            "a day row should say the range the day will reach, not just its sky"
        )

        tapWhenReady(element("weather-detail-done", in: app))
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) { !conditions.exists && !firstDay.exists },
            "the sheet should close on Done"
        )
    }

    @MainActor
    func testLaunchPerformance() {
        let options = XCTMeasureOptions()
        options.iterationCount = Self.launchIterations

        measure(
            metrics: [XCTApplicationLaunchMetric()],
            options: options
        ) {
            makeApp().launch()
        }
    }

    /// Route analysis is off the main actor and unhurried.
    private static let analysisTimeout: TimeInterval = 25
    private static let launchIterations = 3
    private static let renamedHikeName = "Renamed Route"
    private static let searchTerm = "Thumsee"
    /// `WeatherSnapshot.uiTestFixture`, as the badge speaks it. The unit
    /// without its number, because the value is formatted for the device's
    /// locale and may be in Fahrenheit.
    private static let stubbedWeatherCondition = "Partly Cloudy"
    private static let stubbedWeatherUnit = "degrees"
}
