//
//  SettingsUITests+CommonsPhotos.swift
//  OpenHikesUITests
//
//  *Add Photos from Wikimedia Commons* on the Photos settings page: on until
//  the hiker turns it off, off keeps a hike's strip empty, and turned on again
//  the next opening asks — see `SettingsKey.commonsPhotosEnabled`.
//
//  `--ui-test-hike-commons` stands the seeded source in for Commons, so the
//  strip fills within a moment of the line landing when the switch lets it.
//

import XCTest

extension SettingsUITests {
    private static let seededTitle = "Seeded Trail 1"

    @MainActor
    func testTheCommonsSwitchKeepsAHikesStripEmptyUntilTurnedOnAgain() {
        let app = launchApp(arguments: [
            "--ui-test-expanded-sheet",
            "--ui-test-seed-hikes=1",
            "--ui-test-hike-commons",
        ])

        setCommonsSwitch(to: false, expectingDefault: true, in: app)

        // Twice: the second opening shows whatever the first could have
        // added while the list was put back, so an empty strip there is not
        // one caught before a question finished.
        for _ in 1...2 {
            openHikeDetail(in: app, titled: Self.seededTitle)
            XCTAssertTrue(
                photoCaption(in: app).waitForExistence(timeout: UITestTimeout.existence),
                "the line has landed, and with it any question it was owed"
            )
            XCTAssertFalse(
                element("hike-photo-strip", in: app).exists,
                "with the switch off, a hike with no photos should gain none"
            )
            popScreen(in: app)
        }

        setCommonsSwitch(to: true, expectingDefault: false, in: app)
        openHikeDetail(in: app, titled: Self.seededTitle)
        XCTAssertTrue(
            element("hike-photo-strip", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "turned on again, the next opening should ask"
        )
    }

    /// Opens the Photos page, checks the switch reads `expectingDefault`,
    /// flips it to `isOn`, and closes Settings.
    @MainActor
    private func setCommonsSwitch(to isOn: Bool, expectingDefault before: Bool, in app: XCUIApplication) {
        openSettingsPage(.healthAndPhotos, in: app)
        let commons = toggle("commons-photos-toggle", in: app)
        XCTAssertTrue(scrollIntoView(commons, in: app))
        XCTAssertEqual(toggleIsOn(commons), before)
        flip(commons)
        XCTAssertTrue(waitUntilToggle(commons, is: isOn), "tapping the switch should flip it")
        closeSettings(fromPage: true, in: app)
    }

    /// The line under the photo strip, drawn once the hike's line has landed:
    /// one wording for a line with times, another for one without.
    @MainActor
    private func photoCaption(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(
            NSPredicate(
                format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
                "OpenHikes can find photos in your library",
                "This hike\u{2019}s route doesn\u{2019}t record"
            )
        ).firstMatch
    }
}
