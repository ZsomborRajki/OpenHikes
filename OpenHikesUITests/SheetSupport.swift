//
//  SheetSupport.swift
//  OpenHikesUITests
//
//  The map sheet's detents, for every class in this bundle. XCUITest cannot
//  read a detent, so a test drags the grabber and measures where the sheet's
//  top edge comes to rest.
//

import XCTest

/// The heights the map sheet rests at.
nonisolated enum SheetDetent {
    case compact, full, middle

    /// Where the sheet's top edge rests, as a share of the window's height.
    ///
    /// Ranges, because the system rests the middle one 43% of the way down one
    /// phone and 48% down another, and the compact one is a height in points.
    /// Each is wide enough for every phone and leaves out the other two.
    private static let compactTop: ClosedRange<CGFloat> = 0.8...1
    private static let middleTop: ClosedRange<CGFloat> = 0.3...0.65
    private static let fullTop: ClosedRange<CGFloat> = 0...0.2

    /// Where the grabber is let go. Close to the edge for the lowest and the
    /// highest, so the sheet is dragged past the middle one rather than to it.
    private static let compactTarget: CGFloat = 0.95
    private static let middleTarget: CGFloat = 0.5
    private static let fullTarget: CGFloat = 0.08

    var topEdge: ClosedRange<CGFloat> {
        switch self {
        case .compact: Self.compactTop
        case .full: Self.fullTop
        case .middle: Self.middleTop
        }
    }

    var dragTarget: CGFloat {
        switch self {
        case .compact: Self.compactTarget
        case .full: Self.fullTarget
        case .middle: Self.middleTarget
        }
    }
}

/// Long enough for the drag to be taken as a drag rather than a tap.
private let sheetDragPress: TimeInterval = 0.1

extension XCTestCase {
    /// Waits for the sheet to rest at `detent`, and fails naming the height
    /// that was wanted and the one it was at.
    @MainActor
    func expectSheet(
        at detent: SheetDetent,
        in app: XCUIApplication,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let sheet = element("map-sheet", in: app)
        guard sheet.waitForExistence(timeout: UITestTimeout.navigation) else {
            XCTFail("\(prefixed(message))there was no map sheet to be at its \(detent) detent", file: file, line: line)
            return
        }
        var top: CGFloat?
        let settled = waitUntil {
            top = sheet.exists ? sheet.frame.minY / windowFrame(of: app).height : nil
            return top.map(detent.topEdge.contains) ?? false
        }
        XCTAssertTrue(
            settled,
            """
            \(prefixed(message))the map sheet should rest at its \(detent) detent, its top edge \
            \(detent.topEdge) of the way down the window; it was at \(top.map { "\($0)" } ?? "<absent>")
            """,
            file: file,
            line: line
        )
    }

    /// Drags the sheet by its grabber to `detent` and waits for it to land.
    @MainActor
    func dragSheet(
        to detent: SheetDetent,
        in app: XCUIApplication,
        by handle: XCUIElement? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let grabber = handle ?? app.buttons["Sheet Grabber"]
        XCTAssertTrue(
            grabber.waitForExistence(timeout: UITestTimeout.navigation),
            "the sheet should offer a grabber to drag",
            file: file,
            line: line
        )
        let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        pullSheet(from: start, to: detent, in: app)
        expectSheet(at: detent, in: app, file: file, line: line)
    }

    /// Just the gesture, so a measurement can leave the accessibility queries
    /// to `expectSheet` outside its interval.
    @MainActor
    func pullSheet(from start: XCUICoordinate, to detent: SheetDetent, in app: XCUIApplication) {
        start.press(
            forDuration: sheetDragPress,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: detent.dragTarget))
        )
    }
}
