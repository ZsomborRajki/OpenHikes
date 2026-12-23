//
//  OpenHikesUITests+WeatherOverCard.swift
//  OpenHikesUITests
//
//  The weather badge stays live beside a place card, which the map sheet is
//  already presenting. A forecast that the card does not present waits, and
//  comes up only once the card is closed.
//

import XCTest

extension OpenHikesUITests {
    @MainActor
    func testTheForecastOpensOverAPlaceCard() {
        let app = launchApp(arguments: PlaceFixture.aroundArguments + ["--ui-test-weather"])
        let card = openFoundPlaceCard(in: app)

        tapWhenReady(element("weather-badge", in: app))
        let conditions = element("weather-detail-conditions", in: app)
        XCTAssertTrue(
            conditions.waitForExistence(timeout: UITestTimeout.navigation),
            "the badge should open the forecast over the card"
        )
        tapWhenReady(element("weather-detail-done", in: app))
        XCTAssertTrue(waitUntil { !conditions.exists }, "Done should close the forecast")
        XCTAssertTrue(card.exists, "the card should still be up under it")

        app.buttons["places-around-card-close"].tap()
        XCTAssertTrue(waitUntil { !card.exists })
        // A sheet queued behind the card comes up once the card has finished
        // going, so this waits out that much.
        XCTAssertFalse(
            conditions.waitForExistence(timeout: UITestTimeout.brief),
            "closing the card should bring nothing back"
        )
    }
}
