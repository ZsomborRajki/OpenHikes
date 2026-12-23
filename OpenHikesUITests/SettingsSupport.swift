//
//  SettingsSupport.swift
//  OpenHikesUITests
//
//  The way into Settings, its pages and their switches, for the suites that
//  go there.
//

import XCTest

extension XCTestCase {
    @MainActor
    func openSettings(in app: XCUIApplication) {
        let settings = element("settings-button", in: app)
        XCTAssertTrue(
            settings.waitForExistence(timeout: UITestTimeout.existence)
        )
        settings.tap()
        XCTAssertTrue(
            app.navigationBars["Settings"]
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
    }

    /// Pushes one of the pages Settings' menu lists, by its row's identifier,
    /// and waits for the bar over it.
    ///
    /// The bar rather than the row going away: a pushed screen's contents are
    /// in the hierarchy before the push has settled, and a tap aimed at a
    /// switch that is still sliding in lands on the menu underneath it.
    @MainActor
    func pushSettingsPage(
        _ page: SettingsPage,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let row = element(page.rawValue, in: app)
        XCTAssertTrue(
            row.waitForExistence(timeout: UITestTimeout.navigation),
            "Settings should list \(page.title)",
            file: file,
            line: line
        )
        row.tap()
        XCTAssertTrue(
            app.navigationBars[page.title].waitForExistence(timeout: UITestTimeout.navigation),
            "\(page.title) should open from Settings",
            file: file,
            line: line
        )
    }

    /// Opens Settings from the map and pushes one of its pages.
    @MainActor
    func openSettingsPage(
        _ page: SettingsPage,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        openSettings(in: app)
        pushSettingsPage(page, in: app, file: file, line: line)
    }

    /// Back from a page to the menu, and out of Settings.
    @MainActor
    func closeSettings(fromPage: Bool, in app: XCUIApplication) {
        if fromPage {
            popScreen(in: app)
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: UITestTimeout.navigation))
        }
        app.buttons["settings-close"].tap()
    }

    /// The switch itself rather than the row it sits in.
    ///
    /// SwiftUI pushes a `Form` row's identifier down onto the cell as well as
    /// onto the control, and an untyped lookup finds the cell first — which
    /// has no on/off value to read and, tapped, reports nothing back.
    @MainActor
    func toggle(
        _ identifier: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        app.switches.matching(identifier: identifier).firstMatch
    }

    /// Where a `Form` row's switch is, as a share of the row: its trailing
    /// edge, at mid-height — see ``flip(_:)``.
    private static let switchX: CGFloat = 0.9
    private static let switchY: CGFloat = 0.5

    /// Taps the switch rather than the row's label.
    ///
    /// The element carrying the identifier spans the whole row — label
    /// included — and `tap()` lands in the middle of it, which for a SwiftUI
    /// `Toggle` in a `Form` is inert: only the control itself flips. So the
    /// tap is aimed at the trailing edge, where the control is.
    @MainActor
    func flip(_ toggle: XCUIElement) {
        toggle
            .coordinate(withNormalizedOffset: CGVector(dx: Self.switchX, dy: Self.switchY))
            .tap()
    }

    /// A SwiftUI `Toggle` reports its state as the string "0" or "1".
    @MainActor
    func toggleIsOn(_ toggle: XCUIElement) -> Bool {
        (toggle.value as? String) == "1"
    }

    @MainActor
    func waitUntilToggle(
        _ toggle: XCUIElement,
        is expected: Bool,
        timeout: TimeInterval = UITestTimeout.navigation
    ) -> Bool {
        waitUntil(timeout: timeout) { toggleIsOn(toggle) == expected }
    }
}
