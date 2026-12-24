//
//  RecordingUITests+QuickAction.swift
//  OpenHikesUITests
//
//  The Home Screen's *Record a Hike*, on the app's way back from the
//  background. `--ui-test-quick-action` stands in for the press on the icon:
//  the argument's own comment in `AppLaunchEnvironment` says why.
//

import CoreLocation
import XCTest

extension RecordingUITests {
    @MainActor
    func testTheHomeScreenQuickActionStartsARecording() {
        let app = launchedForQuickAction()

        returnByQuickAction(to: app)

        assertRecording(in: app)
    }

    /// *Map Modes* is still up from before the app was left, and the
    /// recording's screen is pushed onto the sheet under it.
    @MainActor
    func testTheHomeScreenQuickActionClosesWhatWasOpenOverTheMap() {
        let app = launchedForQuickAction()
        openMapModes(in: app)

        returnByQuickAction(to: app)

        assertRecording(in: app)
        XCTAssertFalse(element("map-modes-title", in: app).exists, "Map Modes should have closed")
    }

    /// The choice of a file's tracks is presented by the map sheet itself, and
    /// stays up whatever is pushed under it.
    @MainActor
    func testTheHomeScreenQuickActionClosesTheMapSheetsOwnQuestion() {
        let app = launchedForQuickAction(arguments: ["--ui-test-expanded-sheet", "--ui-test-import-gpx=ThumseeTwoDays"])
        let importTracks = element("gpx-track-choice-import", in: app)
        XCTAssertTrue(importTracks.waitForExistence(timeout: UITestTimeout.navigation))

        returnByQuickAction(to: app)

        assertRecording(in: app)
        XCTAssertFalse(importTracks.exists, "the choice of tracks should have closed")
    }

    /// The document picker tells nobody that it was closed for the hiker, and
    /// *Import GPX* then opens nothing for the rest of the launch.
    @MainActor
    func testTheHomeScreenQuickActionLeavesTheFileImporterWorking() {
        let app = launchedForQuickAction(arguments: ["--ui-test-expanded-sheet"])
        let importer = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        tapWhenReady(element("import-gpx-button", in: app))
        // The picker is another process, whose first screen on a new simulator is slow.
        XCTAssertTrue(importer.waitForExistence(timeout: UITestTimeout.trace))

        returnByQuickAction(to: app)

        assertRecording(in: app)
        XCTAssertFalse(importer.exists, "the importer should have closed")
        popScreen(in: app)
        tapWhenReady(element("import-gpx-button", in: app))
        XCTAssertTrue(importer.waitForExistence(timeout: UITestTimeout.trace), "and should open again")
    }

    /// The system share sheet over a hike's screen, which UIKit presents and
    /// which outlives the screen it was opened from.
    @MainActor
    func testTheHomeScreenQuickActionClosesAHikesShareSheet() {
        let app = launchedForQuickAction(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            "--ui-test-hike-link=seeded",
        ])
        openHikeDetail(in: app)
        tapWhenReady(app.buttons["hike-share-menu"])
        tapWhenReady(app.buttons["hike-share-link"])
        let shareSheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(shareSheet.waitForExistence(timeout: UITestTimeout.navigation))

        returnByQuickAction(to: app)

        assertRecording(in: app)
        XCTAssertFalse(shareSheet.exists, "the share sheet should have closed")
    }

    /// The hiker likeliest to press it has just left the trail, and the walk is
    /// already asking whether to record instead. A second question would wait
    /// behind that one and come up once it was answered.
    @MainActor
    func testTheHomeScreenQuickActionAsksNothingBesideTheOffTrailQuestion() {
        let app = launchedForQuickAction(arguments: Self.leftTrail, at: UITestFixture.offTrailCoordinate)
        let offTrail = app.alerts["Off the trail"]
        XCTAssertTrue(offTrail.waitForExistence(timeout: UITestTimeout.navigation))

        returnByQuickAction(to: app)

        XCTAssertTrue(offTrail.waitForExistence(timeout: UITestTimeout.navigation), "the walk's question should stand")
        offTrail.buttons["Keep Following"].tap()
        XCTAssertTrue(waitUntil { !offTrail.exists })
        XCTAssertFalse(
            app.alerts.firstMatch.waitForExistence(timeout: UITestTimeout.brief),
            "and nothing should have waited behind it"
        )
        XCTAssertTrue(element("activity-capsule-pause", in: app).exists, "the walk should still be under way")
    }

    /// *End* on the map's capsule asks over the place card, so closing the
    /// card would take the question with it.
    @MainActor
    func testTheHomeScreenQuickActionLeavesTheEndQuestionOverAPlaceCard() {
        let app = launchedForQuickAction(
            arguments: Self.leftTrail + ["--ui-test-trail-points=seeded"],
            at: UITestFixture.offTrailCoordinate
        )
        tapWhenReady(app.alerts["Off the trail"].buttons["Keep Following"])
        openHikeDetail(in: app)
        scrollToTap(element("hike-place-search", in: app), in: app)
        XCTAssertTrue(element("places-around-nearby", in: app).waitForExistence(timeout: UITestTimeout.navigation))
        scrollToTap(
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", PlaceFixture.foundPlace)).firstMatch,
            in: app
        )
        XCTAssertTrue(element("places-around-card-title", in: app).waitForExistence(timeout: UITestTimeout.navigation))
        tapWhenReady(element("activity-capsule-stop", in: app))
        let question = app.alerts["End this hike?"]
        XCTAssertTrue(question.waitForExistence(timeout: UITestTimeout.navigation))

        returnByQuickAction(to: app)

        XCTAssertFalse(
            app.alerts["Record a Hike"].waitForExistence(timeout: UITestTimeout.brief),
            "nothing should be asked beside it"
        )
        XCTAssertTrue(question.exists, "the question should stand")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(waitUntil { app.alerts.count == 0 }, "and nothing should have waited behind it")
    }

    /// A hiker walks or records, never both, and the record button's menu is
    /// not there to ask from the Home Screen.
    @MainActor
    func testTheHomeScreenQuickActionAsksBeforeEndingAWalk() {
        let app = launchedForQuickAction(arguments: Self.leftTrail, at: UITestFixture.offTrailCoordinate)
        // The seeded walk is under way once its own question is answered.
        let offTrail = app.alerts["Off the trail"]
        XCTAssertTrue(offTrail.waitForExistence(timeout: UITestTimeout.navigation))
        offTrail.buttons["Keep Following"].tap()
        XCTAssertTrue(waitUntil { !offTrail.exists })

        let question = app.alerts["Record a Hike"]
        returnByQuickAction(to: app)
        XCTAssertTrue(
            question.waitForExistence(timeout: UITestTimeout.navigation),
            "a walk under way should be asked about before anything records"
        )
        question.buttons["Cancel"].tap()
        XCTAssertTrue(waitUntil { !question.exists })
        XCTAssertTrue(element("activity-capsule-pause", in: app).exists, "Cancel should leave the walk under way")
        XCTAssertFalse(app.navigationBars["Record Hike"].exists, "and nothing recording")

        returnByQuickAction(to: app)
        XCTAssertTrue(question.waitForExistence(timeout: UITestTimeout.navigation), "and be asked about again")
        question.buttons["End Hike and Record"].tap()
        assertRecording(in: app)
    }

    /// A walk whose hiker has left its trail.
    private static let leftTrail = ["--ui-test-import-gpx=\(UITestFixture.gpxName)", "--ui-test-seed-walks=LeftTrail"]

    /// Location is allowed for as long as the app is used: *Allow Once*
    /// lapses in the background, and the prompt that follows covers whatever
    /// the quick action opened.
    @MainActor
    private func launchedForQuickAction(
        arguments: [String] = [],
        at coordinate: CLLocationCoordinate2D = UITestFixture.trailheadCoordinate
    ) -> XCUIApplication {
        let app = makeApp(arguments: ["--ui-test-enable-location", "--ui-test-quick-action"] + arguments)
        app.resetAuthorizationStatus(for: .location)
        addUIInterruptionMonitor(withDescription: "Location while using the app") { alert in
            let allow = alert.buttons["Allow While Using App"]
            guard allow.exists else { return false }
            allow.tap()
            return true
        }
        setSimulatedLocation(coordinate)
        addTeardownBlock { @MainActor in XCUIDevice.shared.location = nil }
        launch(app)
        answerLaunchPrompt(in: app)
        return app
    }

    @MainActor
    private func returnByQuickAction(to app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            app.wait(for: .runningBackground, timeout: UITestTimeout.navigation),
            "Home should put the app in the background"
        )
        app.activate()
    }

    @MainActor
    private func assertRecording(in app: XCUIApplication) {
        XCTAssertTrue(
            app.navigationBars["Record Hike"].waitForExistence(timeout: UITestTimeout.navigation),
            "the recording's screen should open"
        )
        let stop = element("recording-stop", in: app)
        XCTAssertTrue(stop.waitForExistence(timeout: UITestTimeout.navigation), "with the recording under way")
        XCTAssertTrue(waitUntil { stop.isHittable }, "and nothing over it")
    }
}
