//
//  RecordingUITests+FollowTrails.swift
//  OpenHikesUITests
//
//  *Follow Trails* in *Edit Route*: a walk recorded beside the bundled trail,
//  and a stretch of it drawn along the trail.
//
//  The only place the trail maker's own router is asked the editor's question,
//  over the graph `--ui-test-trail-graph` bundles: every other suite gives
//  *Edit Route* a stub or no router.
//

import CoreLocation
import XCTest

extension RecordingUITests {
    private static let followedHikeName = "Followed Route"
    private static let followTimeout: TimeInterval = 30

    @MainActor
    func testAStretchIsDrawnAlongTheMappedTrail() {
        let app = launchWithLocation(
            at: UITestFixture.reviewableTrace[0],
            arguments: ["--ui-test-expanded-sheet", "--ui-test-trail-graph=\(UITestFixture.trailGraphName)"]
        )
        startRecording(in: app)
        walkRecordedTrace(UITestFixture.reviewableTrace, in: app)
        stopRecording(named: Self.followedHikeName, in: app)
        XCTAssertTrue(
            app.navigationBars[Self.followedHikeName].waitForExistence(timeout: Self.followTimeout),
            "the walk should be saved at once"
        )
        openEditRoute(in: app)

        scrollToTap(element("route-stretch-begin", in: app), in: app, attempts: 8)
        let follow = element("route-stretch-follow", in: app)
        XCTAssertTrue(follow.waitForExistence(timeout: UITestTimeout.existence))
        scrollToTap(follow, in: app, attempts: 8)

        XCTAssertTrue(
            element("route-step-undo", in: app).waitForExistence(timeout: Self.followTimeout),
            "the router should find the bundled trail between the two handles, and the stretch be drawn along it"
        )
        XCTAssertEqual(app.alerts.count, 0, "nothing was refused")
        XCTAssertTrue(waitUntil { element("route-trim-save", in: app).isEnabled })
    }
}
