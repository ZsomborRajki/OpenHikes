//
//  SettingsUITests.swift
//  OpenHikesUITests
//
//  The settings screen and what it governs, what the chosen map lets a hike be
//  kept offline with, and the switches that outlive the screen they are set on.
//

import XCTest

nonisolated final class SettingsUITests: XCTestCase {
    /// A hike's screen offers no download of the map around it: OpenStreetMap's
    /// tiles are never downloaded in bulk, and the OpenHikes map is kept by
    /// country.
    @MainActor
    func testOffersNoBulkDownloadOnOpenStreetMap() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )

        openMapModes(in: app)
        let osm = element("provider-row-osm", in: app)
        XCTAssertTrue(
            osm.waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertTrue(
            osm.isSelected,
            "OpenStreetMap is the keyless default this app ships on"
        )
        closeMapModes(in: app)

        openHikeDetail(in: app)
        scrollIntoView(element("route-style-row", in: app), in: app)
        XCTAssertFalse(
            element("offline-download-button", in: app).exists,
            "a provider that forbids bulk download must not offer the button"
        )
    }

    /// Nothing draws a tile over Apple Maps, so there is none to download or
    /// save, and the hike's screen says so.
    @MainActor
    func testSystemBaseMapOffersNoTileControls() {
        assertOffersNoTileControls(selecting: "apple_maps", named: "Apple Maps")
    }

    /// The same for Apple's satellite map. The hiking routes are on over it and
    /// add nothing to save: the app draws them from squares the layer keeps for
    /// itself.
    @MainActor
    func testSatelliteMapOffersNoTileControls() {
        assertOffersNoTileControls(selecting: "apple_satellite", named: "Apple Satellite")
    }

    @MainActor
    private func assertOffersNoTileControls(selecting providerID: String, named name: String) {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )

        openMapModes(in: app)
        let card = element("provider-row-\(providerID)", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: UITestTimeout.navigation))
        card.tap()
        XCTAssertTrue(waitUntilSelected(card), "the tapped map should become the selected one")
        XCTAssertTrue(
            element("hiking-routes-on", in: app).isSelected,
            "the routes should be drawn over it, or what follows says nothing of them"
        )
        closeMapModes(in: app)

        openHikeDetail(in: app)
        scrollIntoView(element("route-style-row", in: app), in: app)
        XCTAssertFalse(
            element("offline-download-button", in: app).exists,
            "a map that fetches no tiles has nothing to download"
        )
        // The note has to name the selected map, whichever of the two it is.
        let note = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "\(name) uses no downloadable tiles"))
            .firstMatch
        XCTAssertTrue(note.exists, "the note should name \(name)")
    }

    /// *Auto-Save Tiles* is one switch on Settings' storage page, off until the
    /// hiker turns it on. Over a map with no download of its own the hike says
    /// where the switch is, and once it is on, that it is saving. The hike
    /// stays selected under the sheet, so nothing announces the selection again
    /// for the switch.
    @MainActor
    func testAutoSaveIsOneSwitchInSettingsThatTheHikePointsTo() {
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
            ]
        )
        selectMap("osm_raster", in: app)

        openHikeDetail(in: app)
        scrollIntoView(element("route-style-row", in: app), in: app)
        let pointer = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "This map can’t be downloaded"))
            .firstMatch
        XCTAssertTrue(
            pointer.waitForExistence(timeout: UITestTimeout.navigation),
            "a map with no download should say where auto-save is turned on"
        )

        popScreen(in: app)
        openSettingsPage(.storage, in: app)
        let autoSave = toggle("auto-save-tiles-toggle", in: app)
        XCTAssertTrue(scrollIntoView(autoSave, in: app))
        XCTAssertFalse(toggleIsOn(autoSave), "auto-save is off until the hiker turns it on")
        flip(autoSave)
        XCTAssertTrue(waitUntilToggle(autoSave, is: true))
        closeSettings(fromPage: true, in: app)

        openHikeDetail(in: app)
        scrollIntoView(element("route-style-row", in: app), in: app)
        let saving = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Auto-saving tiles near the trail"))
            .firstMatch
        XCTAssertTrue(
            saving.waitForExistence(timeout: UITestTimeout.navigation),
            "with the switch on, the selected hike is being saved for"
        )
    }

    /// A switch still holds its value once the screen has been left and opened
    /// again. Not Background Trail Tracking, which asks for location
    /// authorization.
    ///
    /// Within one launch, because UI-testing defaults are wiped at startup.
    @MainActor
    func testSettingsTogglesHoldTheirValue() {
        let app = launchApp()

        openSettingsPage(.healthAndPhotos, in: app)

        let photos = toggle("save-photos-to-library-toggle", in: app)
        XCTAssertTrue(
            scrollIntoView(photos, in: app),
            "the toggle has to be fully on screen before it can be aimed at"
        )
        let photosBefore = toggleIsOn(photos)
        flip(photos)
        XCTAssertTrue(
            waitUntilToggle(photos, is: !photosBefore),
            "tapping a toggle should flip it"
        )

        closeSettings(fromPage: true, in: app)
        openSettingsPage(.healthAndPhotos, in: app)

        XCTAssertTrue(scrollIntoView(photos, in: app))
        XCTAssertEqual(
            toggleIsOn(photos),
            !photosBefore,
            "a toggle's value should survive its screen being rebuilt"
        )
    }

    /// The privacy policy and the terms, reached from Settings alone. App
    /// Review 5.1.1(i) fails a binary whose policy is not linked inside the
    /// app, and a hiker need never open the subscription's screen, which links
    /// both. A hiker who publishes a hike agrees to the terms.
    ///
    /// Neither link is tapped, because Safari takes the test out of the app.
    @MainActor
    func testPrivacyPolicyIsReachableWithoutTheSupportScreen() {
        let app = launchApp()

        openSettingsPage(.about, in: app)

        XCTAssertTrue(
            scrollIntoView(element("privacy-policy-link", in: app), in: app),
            "Settings should link the privacy policy"
        )
        XCTAssertTrue(
            scrollIntoView(element("terms-link", in: app), in: app),
            "Settings should link the terms"
        )
    }

    /// Settings' row is the way to OpenHikes Pro, and to **Restore Purchases**
    /// for a subscriber reinstalling. It says the subscription is optional.
    /// What the screen says is not read here: StoreKit draws it only once it
    /// has the product, which a UI run need not get.
    @MainActor
    func testProIsOptionalAndReachable() {
        let app = launchApp()

        openSettings(in: app)

        let pro = element("settings-pro-row", in: app)
        XCTAssertTrue(
            scrollIntoView(pro, in: app),
            "Settings should offer OpenHikes Pro on its menu"
        )
        expectLabel(pro, contains: "Optional", "the row says the subscription is optional")
        pro.tap()

        XCTAssertTrue(
            element("pro-support-screen", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation),
            "the row should open the subscription's screen, where Restore Purchases lives"
        )
    }

    /// A subscriber's row says *Subscribed* and opens the App Store's sheet.
    /// `ProSupportView` dismisses itself for a subscriber, so opening it would
    /// flash a sheet shut in their face.
    @MainActor
    func testASubscribersProRowManagesTheSubscription() {
        let app = launchApp(arguments: ["--ui-test-pro-subscription"])

        openSettings(in: app)
        let manage = element("manage-subscription-row", in: app)
        XCTAssertTrue(
            manage.waitForExistence(timeout: UITestTimeout.navigation),
            "a subscriber's row is the way to the App Store's subscription sheet"
        )
        expectLabel(manage, contains: "Subscribed", "the row says the subscription is held")
        XCTAssertFalse(
            element("settings-pro-row", in: app).exists,
            "a subscriber has Manage Subscription in the support row's place"
        )
    }

    /// The menu is the whole of Settings' first screen: every page a launch
    /// lists is a row that can be tapped without scrolling.
    @MainActor
    func testTheMenuFitsOneScreen() {
        let app = launchApp()
        openSettings(in: app)

        let rows = SettingsPage.alwaysListed.map(\.rawValue) + ["settings-offline-maps", "settings-pro-row"]
        for identifier in rows {
            let row = element(identifier, in: app)
            XCTAssertTrue(row.waitForExistence(timeout: UITestTimeout.navigation), "\(identifier) is on the menu")
            XCTAssertTrue(row.isHittable, "\(identifier) is on screen without scrolling")
        }
        XCTAssertFalse(
            element(SettingsPage.blocked.rawValue, in: app).exists,
            "nobody is blocked, so the menu has no row for it"
        )
    }

    /// Every row opens the page it names, with one of the page's own controls
    /// on it: a row that pushed the wrong page would still have a bar with a
    /// title.
    @MainActor
    func testEveryPageOpensFromTheMenu() throws {
        let app = launchApp()
        openSettings(in: app)

        let controls: [SettingsPage: String] = [
            .iCloud: "cloud-sync-toggle",
            .hiking: "auto-pause-toggle",
            .lockScreen: "live-activities-toggle",
            .healthAndPhotos: "saves-hikes-to-health-toggle",
            .storage: "storage-total",
            .appIcon: "app-icon-AppIcon",
            .about: "app-version-row",
        ]
        for page in SettingsPage.alwaysListed {
            pushSettingsPage(page, in: app)
            let control = try XCTUnwrap(controls[page], "\(page.title) has no control named here")
            XCTAssertTrue(
                element(control, in: app).waitForExistence(timeout: UITestTimeout.navigation),
                "\(page.title) should hold \(control)"
            )
            popScreen(in: app)
            XCTAssertTrue(
                app.navigationBars["Settings"].waitForExistence(timeout: UITestTimeout.navigation),
                "back from \(page.title) is the menu"
            )
        }
    }
}
