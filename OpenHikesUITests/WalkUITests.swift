//
//  WalkUITests.swift
//  OpenHikesUITests
//
//  Walking a followed trail: the walk that starts once matched fixes show the
//  hiker moving along it, its controls, the summary an end produces, and the
//  History that lists it.
//
//  Not in CI: every test here drives simulated Core Location at a pace, which a
//  shared runner makes slow and flaky.
//

import CoreLocation
import XCTest

nonisolated final class WalkUITests: XCTestCase {
    /// Opening a trail is not walking it. So the launch starts a kilometre off
    /// the trail, where a fix matches nothing, and walks onto it afterwards.
    @MainActor
    func testWalkStartsOnceTheHikerMovesAndPauses() {
        let app = launchWithLocation(
            at: UITestFixture.offTrailCoordinate,
            arguments: ["--ui-test-expanded-sheet", "--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        XCTAssertFalse(
            element("walk-controls", in: app).exists,
            "looking at a trail must not offer walk controls before a fix matched it"
        )

        let phase = walkOntoTheTrail(in: app)
        expectLabel(phase, contains: "Active")

        // Putting the pill away is not an end.
        let pill = element("walk-started-pill", in: app)
        XCTAssertTrue(pill.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertTrue(pill.label.contains(UITestFixture.importedHikeTitle), "the pill names the trail: \(pill.label)")
        element("walk-started-pill-dismiss", in: app).tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: UITestTimeout.existence))
        expectLabel(phase, contains: "Active")

        let toggle = app.buttons["walk-toggle"]
        toggle.tap()
        expectLabel(phase, contains: "Paused")
        XCTAssertFalse(
            app.buttons["Pause"].exists,
            "the recording's own Pause must not appear on a hike screen"
        )

        toggle.tap()
        expectLabel(phase, contains: "Active")
    }

    /// The navigation bar's Start begins a walk off the route, where no fix
    /// could, and becomes its Pause, the only one on the screen, with End
    /// beside it. No pill announces a start the hiker asked for.
    @MainActor
    func testStartingAWalkByHandTurnsTheButtonIntoPause() {
        let app = launchWithLocation(
            at: UITestFixture.offTrailCoordinate,
            arguments: ["--ui-test-expanded-sheet", "--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        let toggle = app.buttons["walk-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertEqual(toggle.label, "Start Hike")
        XCTAssertFalse(element("walk-controls", in: app).exists)

        toggle.tap()
        let phase = element("walk-phase", in: app)
        XCTAssertTrue(phase.waitForExistence(timeout: UITestTimeout.existence))
        expectLabel(phase, contains: "Active")
        expectLabel(toggle, contains: "Pause Hike")
        XCTAssertTrue(element("walk-controls", in: app).exists, "End is beside it in the bar")
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "label == %@", "Pause Hike")).count,
            1,
            "Pause is the bar's alone; neither the controls group nor the map's capsule carries one here"
        )
        XCTAssertFalse(element("walk-started-pill", in: app).exists)

        toggle.tap()
        expectLabel(phase, contains: "Paused")
        expectLabel(toggle, contains: "Resume Hike")
        toggle.tap()
        expectLabel(phase, contains: "Active")
    }

    /// History draws the progress card above the trail's walks while one is
    /// running, and only then.
    @MainActor
    func testHistoryShowsTheWalkInProgressAboveItsWalks() {
        let app = makeApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-import-gpx=\(UITestFixture.gpxName)",
        ])
        launch(app)
        openHikeDetail(in: app)
        app.segmentedControls["walk-segment"].buttons["History"].tap()
        XCTAssertTrue(element("walk-history-empty", in: app).waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertFalse(element("trail-progress", in: app).exists, "no walk, no card")

        app.buttons["walk-toggle"].tap()

        XCTAssertTrue(
            element("trail-progress", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "a walk started from History shows its progress there"
        )
        XCTAssertTrue(element("walk-controls", in: app).exists, "with its End")
        XCTAssertTrue(element("walk-history-empty", in: app).exists, "above the walks, not instead of them")
    }

    /// A walk's percentage is coverage, and its summary can be opened again
    /// from the trail's History.
    @MainActor
    func testEndingAWalkShowsItsSummaryAndListsIt() {
        let app = launchWithLocation(
            at: UITestFixture.trailPoints[0],
            arguments: ["--ui-test-expanded-sheet", "--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        // Started by hand at the trailhead, so every metre of the fixture is
        // left to move the progress row: an automatic start would spend the 116
        // m on starting.
        _ = startWalkByHand(in: app)
        // Four points span 116 m, past the minimum a walk needs to be kept.
        let progress = element("trail-progress", in: app)
        XCTAssertTrue(progress.waitForExistence(timeout: UITestTimeout.existence))
        for point in UITestFixture.trailPoints[1...3] {
            let before = progress.value as? String
            Thread.sleep(forTimeInterval: UITestFixture.paceSeconds)
            setSimulatedLocation(point)
            XCTAssertTrue(
                waitUntilValueChanges(from: before, on: progress),
                "the fix at \(point.latitude) never moved the progress row"
            )
        }

        endWalk(in: app)
        XCTAssertTrue(
            app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.navigation)
        )
        let completion = element("walk-completion", in: app)
        XCTAssertTrue(completion.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertTrue(
            (completion.value as? String ?? "").contains("percent"),
            "the summary leads with how much of the trail was covered"
        )

        popScreen(in: app)
        app.segmentedControls["walk-segment"].buttons["History"].tap()
        let row = app.descendants(matching: .any)
            .matching(identifier: "walk-row")
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: UITestTimeout.existence))
        row.tap()
        XCTAssertTrue(
            app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.navigation)
        )
    }

    /// A hiker walks or records, never both: the map's record button asks
    /// before it ends the walk, and then records.
    @MainActor
    func testRecordingMidWalkEndsTheWalkFirst() {
        let app = launchWithLocation(
            at: UITestFixture.trailPoints[0],
            arguments: ["--ui-test-expanded-sheet", "--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        _ = walkOntoTheTrail(in: app)

        popScreen(in: app)
        startRecording(in: app, endingWalk: true)
        let recordingPhase = element("recording-phase", in: app)
        XCTAssertTrue(recordingPhase.waitForExistence(timeout: UITestTimeout.navigation))
        // The phase label can arrive before the controls beside it, so the two
        // that must be there are waited for. The two that must not are read
        // after them, once the screen has finished.
        XCTAssertTrue(
            app.buttons["Pause"].waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertTrue(
            app.buttons["Stop"].waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertFalse(element("walk-controls", in: app).exists)
        XCTAssertFalse(app.buttons["End and Save Hike"].exists)

        popScreen(in: app)
        let walked = awaitHikeRow(titled: UITestFixture.importedHikeTitle, in: app)
        // Waited out: the badge is appended to the label the row is found by,
        // and a redraw can still be catching up.
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { walked.exists && !walked.label.contains("Active") },
            "a walk the recording ended should leave no badge on the hike's row"
        )
    }

    /// The switch owns the chart and the automatic start; the walk's own
    /// controls own its phase. So coverage goes on advancing while the chart
    /// stays parked.
    @MainActor
    func testFollowingOffKeepsTheWalkActiveAndTheChartParked() {
        let app = launchWithLocation(
            at: UITestFixture.offTrailCoordinate,
            arguments: ["--ui-test-expanded-sheet", "--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        // By hand, because the step below needs the fixture's 116 m to move the
        // distance left. Started off the trail so that the trailhead is a fix
        // the walk hears: one taken before the tap belongs to no walk.
        let phase = startWalkByHand(in: app)
        setSimulatedLocation(UITestFixture.trailPoints[0])
        Thread.sleep(forTimeInterval: UITestFixture.paceSeconds)

        let follow = app.switches["Follow This Trail"]
        scrollToTap(follow, in: app)
        XCTAssertEqual(follow.value as? String, "0")
        expectLabel(phase, contains: "Active")
        let progress = element("trail-progress", in: app)
        XCTAssertTrue(scrollUntilVisible(progress, in: app))
        let chart = element("elevation-chart", in: app)
        let parked = chart.value as? String
        XCTAssertNotNil(parked)
        let before = progress.value as? String
        let remainingBefore = before?.components(separatedBy: ", ").last
        // One move of 116 m, which is within the walk's gap bound, and not
        // several quick ones: Core Location does not deliver a static fix again
        // after the publish throttle.
        setSimulatedLocation(UITestFixture.trailPoints[3])
        XCTAssertTrue(waitUntilValueChanges(from: before, on: progress))
        let advanced = progress.value as? String
        XCTAssertNotEqual(
            advanced?.components(separatedBy: ", ").last,
            remainingBefore,
            "remaining distance must advance with the walk while the chart is parked"
        )
        XCTAssertEqual(chart.value as? String, parked, "coverage moves, the manual tracker stays put")
        expectLabel(phase, contains: "Active")

        popScreen(in: app)
        openHikeDetail(in: app)
        XCTAssertTrue(scrollUntilVisible(progress, in: app))
        XCTAssertEqual(
            progress.value as? String,
            advanced,
            "reopening must preserve both coverage and remaining distance"
        )

        let toggle = app.buttons["walk-toggle"]
        toggle.tap()
        expectLabel(phase, contains: "Paused")
        scrollToTap(follow, in: app)
        expectLabel(phase, contains: "Paused")
        scrollToTap(follow, in: app)
        toggle.tap()
        expectLabel(phase, contains: "Active")
        XCTAssertEqual(follow.value as? String, "0", "Resume must preserve the display preference")
    }

    /// Ending a walk too short to keep leaves the hike's screen up, and
    /// switching following on there has to make it ready to start again. The
    /// first walk is started by hand, because an automatic start has always
    /// covered more than the threshold.
    @MainActor
    func testFollowingOnRearmsAfterEndingAWalk() {
        let app = launchWithLocation(
            at: UITestFixture.trailPoints[0],
            arguments: ["--ui-test-expanded-sheet", "--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        let phase = startWalkByHand(in: app)
        endWalk(in: app)
        XCTAssertTrue(phase.waitForNonExistence(timeout: UITestTimeout.navigation))

        let follow = app.switches["Follow This Trail"]
        scrollToTap(follow, in: app)
        XCTAssertEqual(follow.value as? String, "0")
        scrollToTap(follow, in: app)
        XCTAssertEqual(follow.value as? String, "1")
        // Out to the fourth point, back to the trailhead and out again, so that
        // two fixes working outwards past 100 m arrive whether or not the fix
        // the switch read again was still fresh enough to count.
        expectLabel(walkOntoTheTrail(in: app, along: [3, 2, 1, 0, 1, 2, 3]), contains: "Active")
    }

    // MARK: - Helpers

    /// The confirming button shares its title with the one that raised the
    /// question, so it is found inside the question.
    @MainActor
    private func endWalk(in app: XCUIApplication) {
        tapWhenReady(element("walk-controls", in: app))
        let question = app.alerts["End this hike?"]
        XCTAssertTrue(
            question.waitForExistence(timeout: UITestTimeout.navigation),
            "ending a hike should ask before closing its record"
        )
        question.buttons["End and Save Hike"].tap()
    }

}

// Shared with the class's other files.
extension WalkUITests {
    /// Walks the trail's first four points and waits for the walk to show. They
    /// are 116 m end to end, past the distance an automatic start waits for.
    ///
    /// Paced and not waited on: a matched fix only proposes a walk, which draws
    /// nothing, and the pace has to outlast `LocationManager`'s one publish a
    /// second.
    @MainActor
    func walkOntoTheTrail(in app: XCUIApplication, along indices: [Int] = [0, 1, 2, 3]) -> XCUIElement {
        for index in indices {
            setSimulatedLocation(UITestFixture.trailPoints[index])
            Thread.sleep(forTimeInterval: UITestFixture.paceSeconds)
        }
        let phase = element("walk-phase", in: app)
        XCTAssertTrue(phase.waitForExistence(timeout: UITestTimeout.trace))
        return phase
    }

    /// The navigation bar's Start, for a test about what a walk does rather
    /// than how one begins.
    @MainActor
    func startWalkByHand(in app: XCUIApplication) -> XCUIElement {
        let toggle = app.buttons["walk-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: UITestTimeout.existence))
        toggle.tap()
        let phase = element("walk-phase", in: app)
        XCTAssertTrue(phase.waitForExistence(timeout: UITestTimeout.existence))
        return phase
    }
}
