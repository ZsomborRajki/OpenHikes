//
//  ScreenshotUITests+Landscape.swift
//  OpenHikesUITests
//
//  Compose the same captures in the side panel: the open Duo's on its side,
//  and an iPad's. Read the scrolling viewport and the share
//  boxes rather than accepting a hit-test result, which on the Duo comes from
//  the folded-away cover display and on an iPad is no for the whole panel.
//

import XCTest

extension ScreenshotUITests {
    private static let landscapeContentMargin: CGFloat = 12
    static let mapQuietInterval: TimeInterval = 3
    /// How long a map has to draw its tiles in and come to rest. A map with
    /// relief works each tile's light and contours out on the device, which
    /// a Debug build on a simulator is slow at: OpenHikes Terrain Dark under
    /// the recording was still drawing tiles twenty seconds after its last
    /// zoom, where the flat maps are done in five.
    static let mapSettleTimeout: TimeInterval = 120

    /// How many drags the panel gets to come back to its top.
    private static let panelTopPasses = 8

    /// Importing photos leaves the panel scrolled to Find Photos. Bring it
    /// back to its top, so the hike's screen reads from its profile down
    /// beside the map it is drawn on, and the chart is there to be tapped.
    ///
    /// Drawn down until a drag moves nothing, which is the top. The hike's
    /// title used to be drawn up to the panel's top edge instead, while the
    /// title was the first thing on the screen; with the profile above it, an
    /// iPad's panel runs out of screen to scroll before the title gets there.
    ///
    /// Each look waits for the chart to come to rest. A panel drawn down at
    /// its top springs back, and read on the way the chart is never where it
    /// was: on the open iPhone Duo eight drags at the top all read as moves.
    ///
    /// From the panel's leading edge, because a drag across the chart moves
    /// its tracker and not the panel.
    @MainActor
    func positionLandscapeHikeHeader(in app: XCUIApplication) {
        let chart = element("elevation-chart", in: app)
        let container = scrollContainer(in: app)
        let display = screenshotDisplay(in: app)
        for _ in 0..<Self.panelTopPasses {
            let before = restingFrame(of: chart)
            let viewport = container.frame.intersection(windowFrame(of: app))
                .insetBy(dx: 0, dy: Self.landscapeContentMargin)
            let start = CGPoint(x: container.frame.minX + 8, y: viewport.midY)
            XCTAssertTrue(ScreenshotDisplayGesture.drag(
                from: start, to: CGPoint(x: start.x, y: start.y + viewport.height / 2), on: display
            ))
            if let before, let after = restingFrame(of: chart), before == after {
                XCTAssertTrue(
                    viewport.intersects(after),
                    "the top of the hike's screen should show its elevation chart"
                )
                return
            }
        }
        attachScreenshotEvidence(named: "Panel did not come back to its top", in: app)
        XCTFail("the side panel should scroll back to the top of the hike's screen")
    }

    /// Where `target` is once it has stopped moving, or `nil` where it is
    /// not on the screen at all.
    @MainActor
    private func restingFrame(of target: XCUIElement) -> CGRect? {
        guard target.exists else { return nil }
        var last: CGRect?
        var frame = target.frame
        _ = waitUntil(timeout: UITestTimeout.navigation) {
            frame = target.frame
            defer { last = frame }
            return frame == last
        }
        return frame
    }

    @MainActor
    func positionScreenshotGallery(in app: XCUIApplication) {
        let strip = element("hike-photo-strip", in: app)
        guard isPanelBesideTheMap(in: app) else {
            XCTAssertTrue(scrollIntoView(strip, in: app))
            return
        }
        // An iPad's panel is tall enough to show the gallery under the chart
        // that was just tapped, with nothing scrolled: the whole frame as it
        // stands, and a strip that no drag could bring to the bottom edge.
        let viewport = scrollContainer(in: app).frame.intersection(windowFrame(of: app))
        if viewport.contains(strip.frame) { return }
        alignInScreenshotViewport(
            strip, edge: .bottom, tolerance: 24, in: app, named: "Landscape gallery", leadingDrag: true
        )
    }

    @MainActor
    func arrangeLandscapeShareCard(in app: XCUIApplication) {
        let window = windowFrame(of: app)
        guard window.width > window.height else { return }
        let stats = walkShareBox(.stats, in: app)
        let route = walkShareBox(.route, in: app)
        let before = stats.frame
        let margin = Self.landscapeContentMargin
        let title = app.staticTexts["Share Hike"]
        let titleBottom = title.exists ? title.frame.maxY : window.minY
        let target = CGPoint(
            x: window.minX + margin + before.width / 2,
            y: max(before.midY + margin, titleBottom + margin + before.height / 2)
        )
        XCTAssertTrue(ScreenshotDisplayGesture.drag(
            from: CGPoint(x: before.midX, y: before.midY), to: target, on: screenshotDisplay(in: app)
        ))
        let controls = element("walk-share-controls", in: app)
        XCTAssertTrue(controls.waitForExistence(timeout: UITestTimeout.navigation))
        stats.tap()
        XCTAssertTrue(controls.waitForNonExistence(timeout: UITestTimeout.navigation))
        // The route's square accessibility frame includes empty space beside
        // its narrow line. Keep the figures left of that line's center.
        XCTAssertLessThan(stats.frame.maxX, route.frame.midX, "the figures should sit beside the route")
    }

    /// Element gestures can miss a Duo's display: ten zooms left the
    /// measured stroke unchanged. Target the capture's display explicitly
    /// whenever the device has two screens.
    @MainActor
    func zoomRecordingMapOut(in app: XCUIApplication) {
        let map = mapElement(in: app)
        let display = screenshotDisplay(in: app)
        guard XCUIScreen.screens.count > 1 else {
            map.twoFingerTap()
            return
        }
        let area = openMapArea(in: app)
        XCTAssertTrue(ScreenshotDisplayGesture.tapWithTwoFingers(
            at: CGPoint(x: area.midX, y: area.midY), on: display
        ))
    }

    /// Observe rendered tiles and their final redraw, including replacement
    /// of lower-resolution fallback tiles after the camera move.
    ///
    /// `requireTerrain` also asks for most of the map to be coloured land, and
    /// `rejectSmallLoadingPatches` for next to none of it to be loading grid:
    /// what a frame can ask depends on its map's palette, which
    /// ``screenshotMapSample(in:on:map:requireTerrain:rejectSmallLoadingPatches:)``
    /// has the reasons for.
    @MainActor
    func settleScreenshotMapTiles(
        in app: XCUIApplication,
        on map: ScreenshotMap,
        requireTerrain: Bool = false,
        rejectSmallLoadingPatches: Bool = false
    ) {
        let display = screenshotDisplay(in: app)
        var previousSignature: Int?
        var stableSince = ProcessInfo.processInfo.systemUptime
        let ready = waitUntil(timeout: Self.mapSettleTimeout) {
            guard let sample = screenshotMapSample(
                in: app,
                on: display,
                map: map,
                requireTerrain: requireTerrain,
                rejectSmallLoadingPatches: rejectSmallLoadingPatches
            ), sample.hasTiles else {
                previousSignature = nil
                return false
            }
            let now = ProcessInfo.processInfo.systemUptime
            if previousSignature != sample.signature { stableSince = now }
            previousSignature = sample.signature
            return now - stableSince >= Self.mapQuietInterval
        }
        if !ready {
            attachScreenshotEvidence(named: "Map still loading", in: app)
        }
        XCTAssertTrue(ready, "map tiles should replace the placeholder grid and finish redrawing after framing")
    }

    /// Waits until nothing in the capture has changed for the quiet interval
    /// the map frames wait for: what a frame whose map is not most of the
    /// picture waits on, *Map Modes* for its cards' previews and the weather
    /// for its sheet.
    @MainActor
    func settleScreenshotScreen(in app: XCUIApplication, until message: String) {
        let display = screenshotDisplay(in: app)
        var previous: Int?
        var stableSince = ProcessInfo.processInfo.systemUptime
        let settled = waitUntil(timeout: UITestTimeout.trace) {
            let signature = screenshotSignature(on: display)
            let now = ProcessInfo.processInfo.systemUptime
            if signature == nil || previous != signature { stableSince = now }
            previous = signature
            return signature != nil && now - stableSince >= Self.mapQuietInterval
        }
        if !settled {
            attachScreenshotEvidence(named: "Screen still drawing", in: app)
        }
        XCTAssertTrue(settled, message)
    }
}
