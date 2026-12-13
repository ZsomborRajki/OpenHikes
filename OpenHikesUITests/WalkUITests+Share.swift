//
//  WalkUITests+Share.swift
//  OpenHikesUITests
//
//  Sharing a walk as a picture: *Share* on the summary opens the card on one
//  of the hike's own photographs, with the others, the map and the library in
//  a strip beside it — a box that moves when dragged and shows its options
//  when tapped, the card's shape, a box hidden and brought back, and the
//  share item ready to send. And the same card from the hike's own *Share*.
//

import XCTest

extension WalkUITests {
    @MainActor
    func testSharingAWalkPutsItsFiguresOverAPhoto() {
        let app = launchWalkShare()
        let stats = openWalkShare(in: app)
        XCTAssertTrue(app.buttons["walk-share-library"].exists, "and the library beside the hike's photos")
        XCTAssertTrue(walkShareBox(.route, in: app).exists)
        attachScreenshot(of: app, named: "Share card, as opened")

        // A first card opens with its figures selected, which is how a hiker
        // learns the boxes are theirs to change.
        let controls = element("walk-share-controls", in: app)
        XCTAssertTrue(controls.waitForExistence(timeout: UITestTimeout.existence), "a first card shows a box's options")

        // Straight up, away from the corner the figures are held in. A box
        // comes to rest on any line within a few points of where it was let
        // go, so this allows for the pull.
        let before = stats.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let grab = origin.withOffset(CGVector(dx: before.midX, dy: before.midY))
        grab.press(
            forDuration: Self.shareDragPress,
            thenDragTo: grab.withOffset(CGVector(dx: 0, dy: -Self.shareDragUp))
        )
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) {
                abs(stats.frame.midY - (before.midY - Self.shareDragUp)) <= Self.sharePull
                    && abs(stats.frame.midX - before.midX) <= Self.sharePull
            },
            "a dragged box stays where it was let go"
        )
        XCTAssertTrue(controls.waitForExistence(timeout: UITestTimeout.existence), "and shows its options again")
        attachScreenshot(of: app, named: "Share card, figures moved and selected")
        stats.tap()
        XCTAssertTrue(controls.waitForNonExistence(timeout: UITestTimeout.existence), "a tap puts them away")
        stats.tap()
        XCTAssertTrue(controls.waitForExistence(timeout: UITestTimeout.existence), "and another brings them back")
        XCTAssertTrue(app.buttons["walk-share-send"].isEnabled, "the card is ready to send")
    }

    @MainActor
    func testShareCardChangesItsPictureShapeAndBoxes() {
        let app = launchWalkShare()
        let stats = openWalkShare(in: app)
        let route = walkShareBox(.route, in: app)
        let picture = element("walk-share-picture", in: app)

        // Another of the hike's photographs, one tap away.
        let second = app.buttons["walk-share-photo-1"]
        second.tap()
        XCTAssertTrue(waitUntilSelected(second), "the card moves to the photo that was tapped")
        XCTAssertTrue(route.exists)

        // The map draws the trail where it runs, so the route box goes.
        let map = app.buttons["walk-share-map"]
        map.tap()
        XCTAssertTrue(waitUntilSelected(map), "Map always gives a card")
        XCTAssertTrue(route.waitForNonExistence(timeout: UITestTimeout.existence), "and draws the route itself")
        attachScreenshot(of: app, named: "Share card, on the map")
        second.tap()
        XCTAssertTrue(route.waitForExistence(timeout: UITestTimeout.existence), "back on a photo, so is the route box")

        // A story to begin with; a square is as tall as it is wide.
        XCTAssertGreaterThan(picture.frame.height, picture.frame.width * Self.storyHeightShare)
        let square = app.buttons["walk-share-format-square"]
        square.tap()
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { abs(picture.frame.height - picture.frame.width) < 2 },
            "the card takes the shape chosen"
        )
        XCTAssertTrue(square.isSelected)
        attachScreenshot(of: app, named: "Share card, square")

        // Hidden from the box's own options, and back from the layout menu.
        if !element("walk-share-controls", in: app).exists { stats.tap() }
        tapWhenReady(app.buttons["walk-share-hide"])
        XCTAssertTrue(stats.waitForNonExistence(timeout: UITestTimeout.existence), "Hide takes the box off the card")
        tapWhenReady(app.buttons["walk-share-layout"])
        tapWhenReady(app.buttons["walk-share-reset"])
        XCTAssertTrue(stats.waitForExistence(timeout: UITestTimeout.existence), "Reset Layout brings it back")
    }

    /// A box can be drawn smaller than two fingertips, so with one selected a
    /// pinch anywhere on the picture resizes it.
    @MainActor
    func testPinchingThePictureResizesTheSelectedBox() {
        let app = launchWalkShare()
        openWalkShare(in: app)
        let route = walkShareBox(.route, in: app)
        let picture = element("walk-share-picture", in: app)
        route.tap()
        XCTAssertTrue(
            element("walk-share-controls", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "precondition: the route box is selected"
        )
        let before = route.frame

        picture.pinch(withScale: Self.sharePinch, velocity: 1)

        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { route.frame.width > before.width * Self.sharePinchFloor },
            "a pinch on the picture grows the selected box, from \(before.width) to \(route.frame.width)"
        )
        XCTAssertTrue(
            element("walk-share-controls", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "and its options come back once the fingers lift"
        )
    }

    /// *Share Picture* under the hike's own *Share* opens the card of its
    /// latest walk, and closing it comes back to the hike's screen.
    @MainActor
    func testHikeShareMenuOffersItsLatestWalkAsAPicture() {
        let app = launchWalkShare()
        openHikeDetail(in: app)

        tapWhenReady(app.buttons["hike-share-menu"])
        tapWhenReady(app.buttons["hike-share-picture"])
        waitForWalkShareCard(in: app)

        tapWhenReady(app.buttons["Close"])
        XCTAssertTrue(
            app.buttons["hike-share-menu"].waitForExistence(timeout: UITestTimeout.navigation),
            "closing the card comes back to the hike"
        )
        XCTAssertFalse(app.buttons["walk-share"].exists, "not to a walk's summary nobody opened")
    }

    /// A story is 16 to 9, so well over this many times as tall as wide.
    private static let storyHeightShare: CGFloat = 1.5
    private static let shareDragUp: CGFloat = 200
    private static let shareDragPress: TimeInterval = 0.2
    /// How far the fingers spread, and the least the box should have grown:
    /// well short of the spread, since a synthesized pinch ends where it
    /// likes.
    private static let sharePinch: CGFloat = 1.6
    private static let sharePinchFloor: CGFloat = 1.15
    /// A little more than ``WalkShareLayout/snapDistance``, which the test
    /// bundle cannot read.
    private static let sharePull: CGFloat = 10

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
