//
//  WalkUITests+Finish.swift
//  OpenHikesUITests
//
//  A walk that reaches its trail's end by itself. It is seeded short of the
//  end, so one fix finishes it.
//
//  With the trail's screen closed the map's location moves the walk on, and it takes
//  only the first fix, the first after a return to the app, and one a long way
//  and some minutes later.
//

import CoreLocation
import XCTest

extension WalkUITests {
    @MainActor
    func testFinishingTheTrailOpensItsSummaryOverTheLibrary() {
        // The prompt holds the first fix back until the library is up.
        let app = launchNearTheEnd(at: UITestFixture.trailheadCoordinate)
        XCTAssertTrue(element("library-history-button", in: app).exists, "the library should be on screen")

        answerLaunchPrompt(in: app)

        XCTAssertTrue(
            app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.trace),
            "a finished trail should open the hike's summary with no screen of the trail's up"
        )
        popScreen(in: app)
        XCTAssertTrue(
            app.navigationBars[UITestFixture.importedHikeTitle].waitForExistence(timeout: UITestTimeout.navigation),
            "and Back is the trail's own screen"
        )
    }

    /// History removes the progress card on the same fix that finishes the walk.
    @MainActor
    func testFinishingTheTrailOpensItsSummaryOverHistory() {
        let app = launchNearTheEnd(at: UITestFixture.offTrailCoordinate)
        answerLaunchPrompt(in: app)
        openHikeDetail(in: app)
        let history = app.segmentedControls["walk-segment"].buttons["History"]
        history.tap()
        XCTAssertTrue(waitUntil { history.isSelected })
        XCTAssertTrue(element("trail-progress", in: app).waitForExistence(timeout: UITestTimeout.navigation))

        setSimulatedLocation(UITestFixture.trailheadCoordinate)

        XCTAssertTrue(app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.trace))
        popScreen(in: app)
        XCTAssertTrue(history.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(history.isSelected)
        XCTAssertTrue(element("walk-row", in: app).waitForExistence(timeout: UITestTimeout.navigation))
    }

    /// The walk ends under End's question, so *Cancel* has nothing left to
    /// carry on with.
    @MainActor
    func testFinishingTheTrailUnderTheEndQuestionOpensItsSummaryOnCancel() {
        let app = launchNearTheEnd(at: UITestFixture.offTrailCoordinate)
        answerLaunchPrompt(in: app)
        tapWhenReady(element("activity-capsule-stop", in: app))
        let question = app.alerts["End this hike?"]
        XCTAssertTrue(question.waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertTrue(capsule(in: app).exists, "the hike should still be under way")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            app.wait(for: .runningBackground, timeout: UITestTimeout.navigation)
                || app.wait(for: .runningBackgroundSuspended, timeout: UITestTimeout.navigation)
        )
        setSimulatedLocation(UITestFixture.trailheadCoordinate)
        app.activate()
        XCTAssertTrue(
            capsule(in: app).waitForNonExistence(timeout: UITestTimeout.trace),
            "the hike should finish under the question"
        )
        question.buttons["Cancel"].tap()

        XCTAssertTrue(app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.navigation))
    }

    /// Nobody asked for this end, so it takes nobody out of what they are doing.
    @MainActor
    func testFinishingTheTrailLeavesTheMakerOpen() {
        let app = launchNearTheEnd(at: UITestFixture.offTrailCoordinate)
        answerLaunchPrompt(in: app)
        openTrailMaker(in: app)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            app.wait(for: .runningBackground, timeout: UITestTimeout.navigation)
                || app.wait(for: .runningBackgroundSuspended, timeout: UITestTimeout.navigation)
        )
        setSimulatedLocation(UITestFixture.trailheadCoordinate)
        app.activate()

        XCTAssertTrue(
            capsule(in: app).waitForNonExistence(timeout: UITestTimeout.trace),
            "the hike should be over"
        )
        XCTAssertFalse(app.navigationBars["Hike Summary"].waitForExistence(timeout: UITestTimeout.brief))
        XCTAssertTrue(element("trail-draft-save", in: app).exists, "the maker should still be up")
    }

    @MainActor
    private func launchNearTheEnd(at coordinate: CLLocationCoordinate2D) -> XCUIApplication {
        let app = launchWithLocation(
            at: coordinate,
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-walks=NearTheEnd",
            ],
            allowedWhileUsing: true
        )
        XCTAssertTrue(
            capsule(in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "the seeded hike should be under way"
        )
        return app
    }

    @MainActor
    private func capsule(in app: XCUIApplication) -> XCUIElement {
        element("activity-capsule-status", in: app)
    }
}
