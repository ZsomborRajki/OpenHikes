//
//  ScreenshotUITests+Terrain.swift
//  OpenHikesUITests
//
//  App Store frame 01, the hero: the walk on a tilted map, with the mountains
//  risen under it.
//

import XCTest

extension ScreenshotUITests {
    /// How far from straight down the map is tilted, in degrees. It is also as
    /// far as MapKit tilts a map at the scale that shows the whole walk on the
    /// 6.9" phone.
    private static let wantedPitch = 35.0
    /// How far past that a tilt may land: MapKit reports whole degrees.
    private static let pitchTolerance = 1.0
    /// The least tilt, in degrees, that reads as relief. A drag that stops
    /// short of ``wantedPitch`` still makes the frame above this.
    private static let minimumPitch = 25.0
    /// What MapKit makes of two fingers drawn up the map, in degrees a point:
    /// 35° for 401 points, measured on the open iPhone Duo. It sizes the first
    /// drag alone; each one after goes by what the one before it did.
    private static let pitchPerPoint = 0.087
    /// The most of the open map's height one tilting drag covers, and how far
    /// up from its bottom edge the drag starts, so it begins and ends on the
    /// map.
    private static let tiltReach: CGFloat = 0.6
    private static let tiltMargin: CGFloat = 0.2
    /// How many drags a tilt gets: a short display needs more than one.
    private static let tiltPasses = 3
    /// The shortest drag worth making, in points. MapKit does not read a short
    /// one as a tilt: 28 points up from 25° laid the open iPhone Duo's map
    /// flat.
    private static let leastTiltTravel = 100.0

    /// Where in the open map a pan of the tilted map takes hold of it, as
    /// shares of its width and height: clear of the pins, the callout, the
    /// weather badge and the buttons.
    private static let panAnchorX: CGFloat = 0.85
    private static let panAnchorY: CGFloat = 0.3
    /// The least the pins have to be off the middle, in points, for a pan to be
    /// worth a gesture.
    private static let recenterSlack: CGFloat = 12
    /// How much further than its far edge is deep the map is drawn back, in
    /// points, and how many times it may be.
    private static let farEdgeMargin: CGFloat = 16
    private static let farEdgePasses = 4

    /// The hero: the tilted walk, with its photographs standing where they were
    /// taken and one of them open. *2D* has to be offered, which shows that the
    /// map can be tilted.
    @MainActor
    func testCapturesTheTrailInThreeDimensions() throws {
        let app = launchApp(arguments: Self.arguments([
            "--ui-test-import-gpx=\(Self.routeFixture)",
            "--ui-test-weather",
            Self.routeHueArgument,
        ]))
        showMap(of: .terrain, in: app)
        openHikeDetail(in: app, titled: Self.routeTitle)
        try importDiscoveredPhotos(in: app, selecting: Self.pinnedPhotoIndexes)
        showWholeRouteOnTheMap(in: app)
        tiltMap(in: app)
        recenterPhotoPins(in: app)

        // The photograph farthest from the eye, which on a tilted map is the
        // topmost: its callout stands over the far end of the walk and clear of
        // the climb.
        let farthest = try XCTUnwrap(photoPins(in: app).first, "the map should be showing photo pins")
        farthest.tap()
        let callout = element("photo-pin-preview", in: app)
        XCTAssertTrue(
            callout.waitForExistence(timeout: UITestTimeout.existence),
            "selecting a photo pin should open a callout previewing the photo"
        )
        drawMapBackFromItsFarEdge(in: app)
        XCTAssertGreaterThanOrEqual(
            callout.frame.minY,
            openMapArea(in: app).minY,
            "the callout should still be whole once the map has been drawn back"
        )
        capture(as: .terrain, of: app)
    }

    /// Tilts the map to ``wantedPitch`` with two fingers drawn up the open part
    /// of it.
    ///
    /// The displays differ by a factor of two in how many points they have, and
    /// MapKit stops a tilt at a pitch that depends on how far out the camera
    /// is. So each drag is sized by what is still missing, at the rate the one
    /// before it had, until the camera is there or goes no further. What would
    /// take less than ``leastTiltTravel`` is left missing.
    ///
    /// The *2D* button says the app took the tilt for one: it is up only while
    /// the terrain is under the tiles.
    @MainActor
    func tiltMap(in app: XCUIApplication) {
        let area = openMapArea(in: app)
        let display = screenshotDisplay(in: app)
        let reach = Double(area.height * Self.tiltReach)
        let start = CGPoint(x: area.midX, y: area.minY + area.height * (1 - Self.tiltMargin))
        var rate = Self.pitchPerPoint
        var pitch = mapPitch(in: app)
        for _ in 0..<Self.tiltPasses {
            let travel = min((Self.wantedPitch - pitch) / rate, reach)
            guard travel >= Self.leastTiltTravel else { break }
            XCTAssertTrue(
                ScreenshotDisplayGesture.dragWithTwoFingers(
                    from: start, to: CGPoint(x: start.x, y: start.y - CGFloat(travel)), on: display
                )
            )
            let reached = mapPitch(in: app)
            // A drag that gained nothing found MapKit's own limit for this
            // scale, and says nothing about the rate.
            guard reached > pitch else { break }
            rate = (reached - pitch) / travel
            pitch = reached
        }
        XCTAssertTrue(
            (Self.minimumPitch...Self.wantedPitch + Self.pitchTolerance).contains(pitch),
            "two fingers drawn up the map should tilt it to about \(Self.wantedPitch)°, not \(pitch)°"
        )
        XCTAssertTrue(
            element("map-flatten-button", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "a tilted map offers 2D"
        )
    }

    /// Draws the photo pins back to the middle of the open map. A map tilts
    /// about its middle, so the near end of the walk swings down the screen, on
    /// an upright iPad off the bottom of it.
    @MainActor
    func recenterPhotoPins(in app: XCUIApplication) {
        let area = openMapArea(in: app)
        guard let pins = Self.bounds(of: photoPins(in: app)) else { return }
        let offset = CGVector(dx: area.midX - pins.midX, dy: area.midY - pins.midY)
        guard hypot(offset.dx, offset.dy) > Self.recenterSlack else { return }
        let anchor = tiltedPanAnchor(in: area)
        panMap(mapElement(in: app), from: anchor, to: CGPoint(x: anchor.x + offset.dx, y: anchor.y + offset.dy))
    }

    /// Draws the map up the screen while its far edge shows along the top of
    /// it, and leaves the map settled.
    ///
    /// MapKit draws a tilted map's ground out to a distance, and flat grey past
    /// it. Whatever draws the map down after the tilt can bring that edge into
    /// the picture, and the room MapKit makes above a pin for its callout does.
    ///
    /// So this is the frame's last move. The grey is only drawn once the ground
    /// short of it is, so each look waits for the map first, which is the wait
    /// ``capture(as:of:)`` makes for the other frames.
    @MainActor
    func drawMapBackFromItsFarEdge(in app: XCUIApplication) {
        let display = screenshotDisplay(in: app)
        let anchor = tiltedPanAnchor(in: openMapArea(in: app))
        for _ in 0..<Self.farEdgePasses {
            settleScreenshotMapTiles(in: app, on: Frame.terrain.map)
            let depth = screenshotMapFarEdgeDepth(in: app, on: display)
            guard depth > 0 else { return }
            let landing = CGPoint(x: anchor.x, y: anchor.y - depth - Self.farEdgeMargin)
            panMap(mapElement(in: app), from: anchor, to: landing)
        }
        settleScreenshotMapTiles(in: app, on: Frame.terrain.map)
        XCTAssertEqual(
            screenshotMapFarEdgeDepth(in: app, on: display),
            0,
            "the map should have been drawn back from its far edge"
        )
    }

    @MainActor
    private func tiltedPanAnchor(in area: CGRect) -> CGPoint {
        CGPoint(x: area.minX + area.width * Self.panAnchorX, y: area.minY + area.height * Self.panAnchorY)
    }
}
