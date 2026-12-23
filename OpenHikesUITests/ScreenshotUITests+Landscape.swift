//
//  ScreenshotUITests+Landscape.swift
//  OpenHikesUITests
//
//  The captures where the sheet is a panel beside the map, on an open iPhone
//  Duo and an iPad. They read the scrolling viewport and never a hit test,
//  which is no use there: see `WindowSupport.swift`. And how long a map is
//  given to settle, on every device.
//

import XCTest

extension ScreenshotUITests {
    private static let landscapeContentMargin: CGFloat = 12
    static let mapQuietInterval: TimeInterval = 3
    /// How long a map has to draw its tiles in and come to rest. A map with
    /// relief works each tile's light and contours out on the device, which is
    /// slow in a Debug build on a simulator: still drawing after twenty
    /// seconds, where a flat map is done in five.
    static let mapSettleTimeout: TimeInterval = 120

    /// How many drags the panel gets to come back to its top.
    private static let panelTopPasses = 8

    /// Draws the panel back to its top, from the photographs the import leaves
    /// it scrolled to, until a drag moves nothing.
    ///
    /// Each look waits for the chart to come to rest: a panel drawn down at its
    /// top springs back, so read on the way the chart always seems to have
    /// moved.
    ///
    /// From the panel's leading edge, because a drag across the chart moves its
    /// tracker and not the panel.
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

    /// Where `target` is once it has stopped moving, or `nil` where it is not
    /// there at all.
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
        // An iPad's panel shows the gallery under the chart with nothing
        // scrolled, and no drag could bring the strip to its bottom edge.
        let viewport = scrollContainer(in: app).frame.intersection(windowFrame(of: app))
        if viewport.contains(strip.frame) { return }
        alignInScreenshotViewport(
            strip, edge: .bottom, tolerance: 24, in: app, named: "Landscape gallery", leadingDrag: true
        )
    }

    /// An element gesture can miss a Duo's display, so where the device has two
    /// screens the capture's own is named.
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

    /// Waits for the tiles to be drawn and for their last redraw, in which
    /// finer tiles replace the ones that stood in for them after the camera
    /// moved.
    ///
    /// `requireTerrain` also asks for most of the map to be colored land, and
    /// `rejectSmallLoadingPatches` for next to none of it to be loading grid.
    /// What a frame can ask depends on its map's palette: see
    /// ``screenshotMapSample(in:on:map:requireTerrain:rejectSmallLoadingPatches:)``.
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
    /// the map frames wait for. For a frame whose map is not most of the
    /// picture: *Map Modes*, for its cards' previews, and the weather.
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
