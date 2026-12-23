//
//  OrientationUITests+PlaceCard.swift
//  OpenHikesUITests
//
//  A place's card with the phone on its side: every row of it can be reached.
//
//  The card scrolls only at its largest detent. At a compact height it opens at
//  its smallest, because `.medium` is inactive there, one swipe takes it to the
//  window's full height, and the next scrolls it. Measured on iOS 18.6 and 27;
//  see `PlaceCardScroll`.
//
//  So the card is held against the window only once it has the window's full
//  height: a row out of reach below that says nothing.
//

import XCTest

extension OrientationUITests {
    /// The seeded place with the most to say, so its card is just taller than a
    /// phone held sideways. A card a few points shorter fails the precondition
    /// below, and needs more to say before this test means anything again.
    private static let placeWithFacts = "Lakeshore Hut"
    /// Swipes the card at full height gets to bring its last row up: one to
    /// scroll it, and one to spare.
    private static let cardSwipes = 2
    /// How far down the window a card at full height may start, as a share of
    /// its height. Measured, it starts at the top edge there, and nearly three
    /// quarters of the way down at its smallest detent.
    private static let fullHeightTopShare: CGFloat = 0.1

    @MainActor
    func testALandscapePlaceCardScrollsToItsLastRow() {
        let app = launchUpright(arguments: PlaceFixture.aroundArguments)
        turn(app, to: .landscapeLeft)
        openPlacesAround(in: app)

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", Self.placeWithFacts)).firstMatch
        scrollToTap(row, in: app)
        let card = element("places-around-card", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: UITestTimeout.navigation), "the row opens the place's card")
        XCTAssertEqual(element("places-around-card-title", in: app).label, Self.placeWithFacts)
        let lastRow = element("trail-place-osm-link", in: app)
        XCTAssertTrue(lastRow.waitForExistence(timeout: UITestTimeout.existence))

        card.swipeUp()
        XCTAssertTrue(
            waitUntil { isAtFullHeight(card, in: app) },
            "one swipe takes the card from its smallest detent to the window's full height"
        )
        XCTAssertFalse(isReachable(lastRow, in: app), "precondition: the card is taller than the landscape window")

        for _ in 0..<Self.cardSwipes where !isReachable(lastRow, in: app) {
            card.swipeUp()
        }
        XCTAssertTrue(isReachable(lastRow, in: app), "the card scrolls to its last row in landscape")
    }

    /// Whether the card starts at the top of the window, where at a compact
    /// height only its largest detent puts it.
    @MainActor
    private func isAtFullHeight(_ card: XCUIElement, in app: XCUIApplication) -> Bool {
        let window = windowFrame(of: app)
        return card.frame.minY - window.minY < window.height * Self.fullHeightTopShare
    }
}
