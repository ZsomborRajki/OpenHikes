//
//  MapModesUITests+Appearance.swift
//  OpenHikesUITests
//
//  The map chosen on *Map Modes* follows the phone's appearance, across the
//  trip out of the app that a hiker makes to change it.
//

import XCTest

extension MapModesUITests {
    /// OpenHikes Terrain, chosen on a light phone, is OpenHikes Terrain Dark
    /// once the app is opened again on a dark one, and the light map again
    /// after that.
    @MainActor
    func testTheMapTurnsDarkWithThePhoneTheNextTimeTheAppIsOpened() {
        keepAppearance()
        XCUIDevice.shared.appearance = .light
        let app = launchApp()
        openMapModes(in: app)
        element("provider-row-osm_terrain", in: app).tap()
        XCTAssertTrue(waitUntilSelected(element("provider-row-osm_terrain", in: app)))
        closeMapModes(in: app)

        reopen(app, afterTurning: .dark)
        openMapModes(in: app)
        XCTAssertTrue(
            waitUntilSelected(element("provider-row-osm_terrain_dark", in: app)),
            "the terrain map should have turned dark with the phone"
        )
        closeMapModes(in: app)

        reopen(app, afterTurning: .light)
        openMapModes(in: app)
        XCTAssertTrue(waitUntilSelected(element("provider-row-osm_terrain", in: app)))
    }

    /// The first launch on a dark phone draws OpenHikes Dark. The light card
    /// chosen there was meant, and stays through a turn of the phone.
    @MainActor
    func testADarkPhoneStartsOnTheDarkMapAndKeepsALightOneChosenThere() {
        keepAppearance()
        XCUIDevice.shared.appearance = .dark
        let app = launchApp()
        openMapModes(in: app)
        XCTAssertTrue(
            waitUntilSelected(element("provider-row-osm_dark", in: app)),
            "nobody has chosen a map, so it should suit the phone"
        )
        element("provider-row-osm", in: app).tap()
        XCTAssertTrue(waitUntilSelected(element("provider-row-osm", in: app)))
        closeMapModes(in: app)

        reopen(app, afterTurning: .light)
        reopen(app, afterTurning: .dark)
        openMapModes(in: app)
        XCTAssertTrue(waitUntilSelected(element("provider-row-osm", in: app)))
    }

    /// Puts the phone's appearance back as it is now, or the next test would
    /// start on another map.
    @MainActor
    private func keepAppearance() {
        let appearance = XCUIDevice.shared.appearance
        addTeardownBlock {
            await MainActor.run { XCUIDevice.shared.appearance = appearance }
        }
    }

    @MainActor
    private func reopen(_ app: XCUIApplication, afterTurning appearance: XCUIDevice.Appearance) {
        XCUIDevice.shared.press(.home)
        // Never through `waitUntil`: it sleeps the main thread, which is where
        // XCTest hears that the app's state changed.
        XCTAssertTrue(
            app.wait(for: .runningBackground, timeout: UITestTimeout.launch)
                || app.wait(for: .runningBackgroundSuspended, timeout: UITestTimeout.navigation),
            "the Home button should take the app off the screen"
        )
        XCUIDevice.shared.appearance = appearance
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: UITestTimeout.launch))
    }
}
