//
//  AccessibilityLabelUITests.swift
//  OpenHikesUITests
//
//  The labels, values and traits this app promises. An audit can tell that a
//  row is reachable and named, but not that the name is the hike's or that the
//  row is the selected one.
//

import XCTest

nonisolated final class AccessibilityLabelUITests: XCTestCase {
    /// The clear button is a glyph and nothing else, and the glyph is hidden as
    /// decoration, so the button needs a label of its own.
    @MainActor
    func testSearchControlsAreNamed() {
        let app = launchApp(arguments: ["--ui-test-expanded-sheet"])

        let search = element("map-search", in: app)
        XCTAssertTrue(
            search.waitForExistence(timeout: UITestTimeout.existence)
        )
        search.tap()
        search.typeText("Thumsee")

        let clear = element("clear-search-button", in: app)
        XCTAssertTrue(
            clear.waitForExistence(timeout: UITestTimeout.existence),
            "typing should offer a way to clear the field"
        )
        XCTAssertEqual(clear.label, "Clear search")

        XCTAssertEqual(
            element("settings-button", in: app).label,
            "Profile and settings"
        )
    }

    /// A row is one tap target, so it is one element. Which hike the map is
    /// drawing is otherwise carried by color alone.
    @MainActor
    func testHikeRowReadsAsOneElementAndReportsSelection() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )

        let row = awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        XCTAssertTrue(
            row.label.hasPrefix(UITestFixture.importedHikeTitle),
            "a row should lead with the hike's name, got \"\(row.label)\""
        )
        XCTAssertGreaterThan(
            row.label.count,
            UITestFixture.importedHikeTitle.count,
            "a row should also carry its subtitle, not just the title"
        )
        // An import selects what it imported.
        XCTAssertTrue(
            waitUntilSelected(row),
            "the hike the map is drawing should report itself as selected"
        )
    }

    /// A walk's row is one element whose label leads with the date, and the
    /// summary's completion figure is spoken as a value and not left as a bar
    /// with nothing to say.
    @MainActor
    func testWalkHistoryAndSummaryReadAsElements() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-walks=HalfLoop",
            ]
        )
        openHikeDetail(in: app)

        let segment = app.segmentedControls["walk-segment"]
        XCTAssertTrue(
            segment.waitForExistence(timeout: UITestTimeout.existence),
            "the two faces of the detail should be a reachable segmented control"
        )
        XCTAssertTrue(segment.buttons["Details"].isSelected, "Details is the face a trail opens on")
        segment.buttons["History"].tap()
        XCTAssertTrue(
            waitUntilSelected(segment.buttons["History"]),
            "the segment should report which face is up"
        )

        let row = app.descendants(matching: .any)
            .matching(identifier: "walk-row")
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: UITestTimeout.existence))
        let year = Calendar.current.component(.year, from: .now)
        XCTAssertTrue(
            row.label.contains("\(year)") || row.label.contains("\(year - 1)"),
            "a walk row should lead with its date, got \"\(row.label)\""
        )
        // One label and not a label and a value, as in every composite row: see
        // ``TrailListRow``. The percentage is in words.
        XCTAssertTrue(
            row.label.contains("50 percent"),
            "the label carries the percentage, got \"\(row.label)\""
        )
        XCTAssertTrue(row.label.contains("Ended"), "and how the walk ended, got \"\(row.label)\"")

        row.tap()
        XCTAssertTrue(
            app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.navigation)
        )
        let completion = element("walk-completion", in: app)
        XCTAssertTrue(completion.waitForExistence(timeout: UITestTimeout.existence))
        let spoken = completion.value as? String ?? ""
        XCTAssertTrue(spoken.contains("50 percent complete"), "got \"\(spoken)\"")
        XCTAssertTrue(spoken.contains("remaining"), "got \"\(spoken)\"")
    }

    /// A figure and its caption are one fact. The caption is drawn in capitals,
    /// which VoiceOver would spell out, and the two averages' "Avg Speed" would
    /// have to be guessed at, so both are spoken in full.
    @MainActor
    func testStatFiguresReadAsLabelAndValue() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )
        openHikeDetail(in: app)

        let distance = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Distance"))
            .firstMatch
        XCTAssertTrue(
            distance.waitForExistence(timeout: UITestTimeout.existence),
            "the stats strip should expose a figure named \"Distance\""
        )
        XCTAssertFalse(
            (distance.value as? String ?? "").isEmpty,
            "a stat figure's number belongs in its accessibility value"
        )

        // The fixture carries a clock, so both averages are drawn.
        for spoken in ["Overall Average Speed", "Moving Average Speed"] {
            let average = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", spoken))
                .firstMatch
            XCTAssertTrue(scrollUntilVisible(average, in: app), "the detail should speak \"\(spoken)\"")
            XCTAssertFalse((average.value as? String ?? "").isEmpty, "with its speed as the value")
        }
    }

    /// The graph has no leaves of its own, so it has to be an element in its
    /// own right, and an adjustable one.
    @MainActor
    func testElevationChartIsReadableAndAdjustable() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )
        openHikeDetail(in: app)

        let chart = element("elevation-chart", in: app)
        XCTAssertTrue(
            chart.waitForExistence(timeout: UITestTimeout.existence)
        )
        XCTAssertEqual(chart.label, "Elevation profile")

        let start = chart.value as? String ?? ""
        XCTAssertFalse(
            start.isEmpty,
            "the graph should read out the point under the tracker"
        )

        // VoiceOver's own increment cannot be sent from out of process, so a
        // drag stands in for it: the spoken value has to follow the tracker.
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            .press(
                forDuration: 0.1,
                thenDragTo: chart.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)
                )
            )
        XCTAssertTrue(
            waitUntilValueChanges(from: start, on: chart),
            "scrubbing should change what the graph reads out"
        )
    }

    /// A bare `Slider` has no accessible name.
    @MainActor
    func testRouteAppearanceControlsAreNamed() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )
        openHikeDetail(in: app)
        openRouteStyle(in: app)

        let slider = element("route-width-slider", in: app)
        XCTAssertTrue(
            slider.waitForExistence(timeout: UITestTimeout.existence)
        )
        XCTAssertEqual(slider.label, "Line width")
        XCTAssertTrue(
            (slider.value as? String ?? "").hasSuffix("points"),
            "the slider should say what its number means, got "
                + "\"\(slider.value as? String ?? "")\""
        )

        let selected = element("route-pattern-directional", in: app)
        XCTAssertTrue(selected.isSelected)
        XCTAssertFalse(
            selected.label.isEmpty,
            "a swatch draws no text, so it needs a label of its own"
        )
    }

    /// Which provider is in use is drawn as a checkmark, which is hidden from
    /// VoiceOver as decoration, so the row carries the trait.
    @MainActor
    func testTileProviderSelectionIsExposed() {
        let app = launchApp()
        openMapModes(in: app)

        let openStreetMap = element("provider-row-osm", in: app)
        XCTAssertTrue(
            openStreetMap.waitForExistence(timeout: UITestTimeout.existence),
            "OpenStreetMap is the keyless default and is always listed"
        )
        XCTAssertTrue(
            openStreetMap.isSelected,
            "the provider the map is drawing with should report as selected"
        )
    }

    @MainActor
    func testStorageRowsReadAsLabelAndValue() {
        let app = launchApp()
        openSettingsPage(.storage, in: app)

        // The total over the bar, and one of the four amounts under it.
        for label in ["On This Device", "Maps Saved with Hikes"] {
            let row = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", label))
                .firstMatch
            XCTAssertTrue(
                scrollIntoView(row, in: app),
                "\(label) should be reachable on Settings' storage page"
            )
            XCTAssertFalse(
                (row.value as? String ?? "").isEmpty,
                "a byte count — or the fact it is still being measured — belongs "
                    + "in the row's value, not in an ellipsis"
            )
        }
    }

    /// The map's own glass controls are built in UIKit, so none of SwiftUI's
    /// labelling applies to them.
    @MainActor
    func testMapPhotoControlsAreNamed() {
        let app = launchApp(
            arguments: [
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )
        openHikeDetail(in: app)

        let camera = element("map-camera-button", in: app)
        XCTAssertTrue(
            camera.waitForExistence(timeout: UITestTimeout.existence),
            "opening a hike should offer the camera pill"
        )
        XCTAssertEqual(camera.label, "Take a photo of this trail")
        XCTAssertEqual(
            element("map-photo-library-button", in: app).label,
            "Add a photo from your library"
        )
    }
}
