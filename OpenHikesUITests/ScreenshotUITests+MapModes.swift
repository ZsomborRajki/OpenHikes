//
//  ScreenshotUITests+MapModes.swift
//  OpenHikesUITests
//
//  App Store frame 05, *Map Modes* open over the walk.
//

import XCTest

/// Where the walk's two ends are drawn down the window.
private struct WalkSpan {
    let north: CGFloat
    let south: CGFloat

    var height: CGFloat { south - north }
    var middle: CGFloat { (north + south) / 2 }
}

extension ScreenshotUITests {
    /// The walk's northern and southern ends, from the fixture's own points:
    /// the landing in Schönau and St. Bartholomä.
    private static let walkNorth = 47.599436
    private static let walkSouth = 47.54402
    /// From the top of *Map Modes*' ✕ up to the sheet's own top edge, in
    /// points: the sheet's padding, and a little for its glass rim.
    private static let mapModesEdgeAboveClose: CGFloat = 20
    /// Room kept between the walk and what stands over the map, in points.
    private static let walkClearance: CGFloat = 16
    /// How far down the window the status bar reaches, as a share of it.
    private static let statusBarShare: CGFloat = 0.07
    /// Where across the window the walk is zoomed from and panned by: on the
    /// lake east of it, because a tap on the drawn line opens its hike.
    private static let lakeX: CGFloat = 0.6
    /// A first guess at how many zoom levels a point of a one-finger zoom moves
    /// the map by, measured again after every pass.
    private static let zoomLevelsPerPoint: CGFloat = 0.007
    /// The longest one-finger zoom drawn in one pass, in points.
    private static let longestZoomDraw: CGFloat = 150
    private static let walkFittingPasses = 4
    /// Close enough to the height wanted, as a share of it.
    private static let walkFitTolerance: CGFloat = 0.06
    /// Close enough to the band's middle to leave alone, in points.
    private static let walkCenteringTolerance: CGFloat = 8

    /// Frames the walk, lowers the map sheet, and opens *Map Modes* over the
    /// map once its tiles have settled.
    ///
    /// *Zoom* fits the walk above the sheet's middle detent, and *Map Modes*
    /// can stand taller than that and cover the walk's southern end. Where it
    /// does, ``fitWalk(between:and:in:)`` draws the walk into the band that is
    /// left, and the sheet is opened again.
    ///
    /// The map sheet goes to its compact detent first, because the *Map Modes*
    /// button rides it no higher than the middle, where the sheet would show
    /// between the two.
    @MainActor
    func showRouteUnderMapModes(in app: XCUIApplication) {
        let zoom = app.buttons["Zoom"]
        XCTAssertTrue(
            scrollIntoView(zoom, in: app),
            "the detail screen should offer to frame the whole route"
        )
        zoom.tap()
        collapseSheet(in: app)
        settleScreenshotMapTiles(in: app, on: Frame.mapModes.map)
        // Read while the map is in reach: under *Map Modes* it is not.
        let south = walkSpan(in: app)?.south
        openMapModes(in: app)
        if let band = openBandAboveMapModes(in: app), let south, south > band.bottom {
            closeMapModes(in: app)
            fitWalk(between: band.top, and: band.bottom, in: app)
            settleScreenshotMapTiles(in: app, on: Frame.mapModes.map)
            openMapModes(in: app)
        }
        XCTAssertTrue(
            element("provider-row-osm", in: app).isSelected,
            "the map behind the sheet, OpenHikes, should be the selected card"
        )
        settleScreenshotScreen(in: app, until: "the Map Modes cards should finish drawing their previews")
    }

    /// The open map *Map Modes* leaves above itself, down the window, with room
    /// to spare at both ends. `nil` beside the side panel, where *Map Modes* is
    /// a card in the middle and the walk stands beside it.
    @MainActor
    private func openBandAboveMapModes(in app: XCUIApplication) -> (top: CGFloat, bottom: CGFloat)? {
        guard !isPanelBesideTheMap(in: app) else { return nil }
        let close = element("map-modes-close", in: app)
        guard close.waitForExistence(timeout: UITestTimeout.navigation) else { return nil }
        let window = windowFrame(of: app)
        let top = window.minY + window.height * Self.statusBarShare + Self.walkClearance
        let bottom = close.frame.minY - Self.mapModesEdgeAboveClose - Self.walkClearance
        return (top: top, bottom: bottom)
    }

    /// Zooms the map out until the walk is as tall as the band from `top` to
    /// `bottom`, then pans it into the band's middle.
    ///
    /// With MapKit's one-finger zoom, which goes by any amount where a
    /// two-finger tap goes by a whole level, and does not turn the map as a
    /// pinch does. How far a point of it zooms is not known ahead, so each pass
    /// measures what the last one did.
    @MainActor
    private func fitWalk(between top: CGFloat, and bottom: CGFloat, in app: XCUIApplication) {
        let display = screenshotDisplay(in: app)
        let window = windowFrame(of: app)
        let wanted = bottom - top
        var rate = Self.zoomLevelsPerPoint
        var span = walkSpan(in: app)
        for _ in 0..<Self.walkFittingPasses {
            guard let walk = span else { break }
            if walk.height <= wanted, walk.height >= wanted * (1 - Self.walkFitTolerance) { break }
            let levels = log2(walk.height / (wanted * (1 - Self.walkFitTolerance / 2)))
            let distance = min(max(levels / rate, -Self.longestZoomDraw), Self.longestZoomDraw)
            let pivot = CGPoint(x: window.minX + window.width * Self.lakeX, y: walk.middle)
            XCTAssertTrue(ScreenshotDisplayGesture.zoomWithOneFinger(at: pivot, drawing: -distance, on: display))
            span = walkSpan(in: app)
            guard let zoomed = span?.height, zoomed > 0 else { break }
            let moved = log2(walk.height / zoomed)
            if abs(moved) > Self.walkFitTolerance / 2 { rate = moved / distance }
        }
        guard let walk = span else { return }
        let offset = (top + bottom) / 2 - walk.middle
        if abs(offset) > Self.walkCenteringTolerance {
            let x = window.minX + window.width * Self.lakeX
            let from = CGPoint(x: x, y: walk.middle)
            panMap(mapElement(in: app), from: from, to: CGPoint(x: x, y: from.y + offset))
        }
        if walk.height > wanted {
            attachScreenshotEvidence(named: "Walk taller than the band Map Modes leaves", in: app)
        }
    }

    /// Where the walk's ends are drawn down the window.
    @MainActor
    private func walkSpan(in app: XCUIApplication) -> WalkSpan? {
        let ends = screenY(ofLatitudes: [Self.walkNorth, Self.walkSouth], in: app)
        guard let north = ends.first, let south = ends.last, ends.count == 2 else { return nil }
        return WalkSpan(north: north, south: south)
    }
}
