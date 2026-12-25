//
//  MapModesUITests+Appearance.swift
//  OpenHikesUITests
//
//  The map follows the phone's appearance, across the trip out of the app a
//  hiker makes to change it.
//

import XCTest

extension MapModesUITests {
    /// OpenHikes Terrain, chosen on a light phone, is OpenHikes Terrain Dark
    /// once the app is opened again on a dark one, and the light map again
    /// after that.
    @MainActor
    func testTheMapTurnsDarkWithThePhoneTheNextTimeTheAppIsOpened() {
        startPhone(in: .light)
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
    /// chosen there was meant, and stays through a change of appearance and
    /// back.
    @MainActor
    func testADarkPhoneStartsOnTheDarkMapAndKeepsALightOneChosenThere() {
        startPhone(in: .dark)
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

    @MainActor
    private func startPhone(in appearance: XCUIDevice.Appearance) {
        let original = XCUIDevice.shared.appearance
        addTeardownBlock { @MainActor in self.setAppearance(original) }
        setAppearance(appearance, fromRoot: true)
    }

    /// On a fresh iOS 27.3 simulator XCTest can report Dark while the phone
    /// stays light. Choose and check the card in Settings itself.
    @MainActor
    private func setAppearance(_ appearance: XCUIDevice.Appearance, fromRoot: Bool = false) {
        guard #available(iOS 27, *), appearance == .light || appearance == .dark else {
            XCUIDevice.shared.appearance = appearance
            XCTAssertTrue(waitUntil { XCUIDevice.shared.appearance == appearance })
            return
        }

        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        // Start clean in case another run left Settings on a different page.
        // On the return trips it is already on Appearance.
        if fromRoot { settings.launch() } else { settings.activate() }
        let image = appearance == .dark ? "AppearanceDark" : "AppearanceLight"
        let card = settings.buttons.containing(NSPredicate(format: "label == %@", image)).firstMatch
        if !card.exists {
            tapWhenReady(settings.buttons["com.apple.settings.appearance"])
        }
        tapWhenReady(card)
        XCTAssertTrue(waitUntilSelected(card), "Settings should select the requested appearance")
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
        setAppearance(appearance)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: UITestTimeout.launch))
    }
}
