//
//  AccessibilityUITests+EditRoute.swift
//  OpenHikesUITests
//
//  *Edit Route*: the trimmer, the offer to take off a stretch that was not
//  walked, and the sections of a recording to check.
//

import XCTest

extension AccessibilityUITests {
    /// The fixture ends with a drive, so the screen is audited with its offer
    /// drawn.
    @MainActor
    func testEditRoutePassesAccessibilityAudit() throws {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.walkThenDriveName)",
            ]
        )
        openHikeDetail(in: app, titled: UITestFixture.walkThenDriveTitle)
        openEditRoute(in: app)
        XCTAssertTrue(
            element("route-trim-remove-end", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the line should be measured, and its drive offered, before the audit"
        )
        let end = element("route-trim-end", in: app)
        XCTAssertTrue(end.exists)
        XCTAssertEqual(end.label, "End of route")
        XCTAssertFalse((end.value as? String ?? "").isEmpty, "a handle says how far along the route it stands")
        let onTheMap = element("route-trim-end-handle", in: app)
        XCTAssertTrue(onTheMap.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertEqual(onTheMap.label, end.label)
        XCTAssertEqual(onTheMap.value as? String, end.value as? String, "the same handle on the map says the same")

        try audit(app)
    }

    /// The same screen with a stretch picked out: the card of what can be done
    /// with it, and the handles saying what they now mark.
    @MainActor
    func testEditRouteStretchPassesAccessibilityAudit() throws {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.walkThenDriveName)",
            ]
        )
        openHikeDetail(in: app, titled: UITestFixture.walkThenDriveTitle)
        openEditRoute(in: app)
        scrollToTap(element("route-stretch-begin", in: app), in: app, attempts: 8)
        XCTAssertTrue(
            element("route-stretch-follow", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the stretch should be picked out before the audit"
        )
        let end = element("route-trim-end", in: app)
        XCTAssertTrue(waitUntil { end.label == "End of stretch" })
        let figure = end.value as? String ?? ""
        XCTAssertFalse(figure.isEmpty, "a handle says how far along the route it stands")

        try audit(app)

        // Scrolling down to the button can have raised the sheet over the map.
        dragSheet(to: .middle, in: app)
        let onTheMap = element("route-trim-end-handle", in: app)
        XCTAssertTrue(onTheMap.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertEqual(onTheMap.label, "End of stretch")
        XCTAssertEqual(onTheMap.value as? String, figure, "the same handle on the map says the same")
    }

    /// The sections to check, where a decision is drawn as a checkmark. Two
    /// choices that read alike would be unusable without sight: the difference
    /// between them is the shape of a line on a map. The notice that leads here
    /// is swept on the way.
    @MainActor
    func testRouteChecksAreReadable() throws {
        let app = launchWithLocation(
            at: UITestFixture.reviewableTrace[0],
            arguments: ["--ui-test-expanded-sheet", "--ui-test-trail-graph=\(UITestFixture.trailGraphName)"]
        )
        startRecording(in: app)
        walkRecordedTrace(UITestFixture.reviewableTrace, in: app)
        stopRecording(named: Self.checkedHikeName, in: app)
        XCTAssertTrue(
            app.navigationBars[Self.checkedHikeName].waitForExistence(timeout: Self.checkTimeout),
            "a snapped recording should be saved at once"
        )
        let notice = element("hike-route-check", in: app)
        XCTAssertTrue(notice.waitForExistence(timeout: UITestTimeout.existence))
        XCTAssertTrue(
            notice.label.hasPrefix("Check Route"),
            "the notice is one element that says what it is for, said \"\(notice.label)\""
        )
        try audit(app)

        openRouteChecks(in: app, saying: "1 section to check")
        let keepTrail = element("review-choice-trail", in: app)
        let useGPS = element("review-choice-gps", in: app)
        XCTAssertTrue(keepTrail.waitForExistence(timeout: Self.checkTimeout))
        XCTAssertFalse(
            keepTrail.label.isEmpty,
            "each option has to name the line it would keep"
        )
        XCTAssertFalse(useGPS.label.isEmpty)
        XCTAssertTrue(
            keepTrail.isSelected,
            "the standing choice is drawn as a checkmark, which is decoration "
                + "— the trait is what carries it"
        )
        XCTAssertFalse(useGPS.isSelected)

        try audit(app)
    }

    /// Reading a saved line and its trace back is slow on a cold simulator.
    private static let checkTimeout: TimeInterval = 30
    private static let checkedHikeName = "Checked Route"
}
