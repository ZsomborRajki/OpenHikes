//
//  WindowSupport.swift
//  OpenHikesUITests
//
//  Where the app's window is, whether XCUITest's hit test can be believed in
//  it, and how it is turned. The first two have one answer on every iPhone and
//  another on the iPhone Duo's inner display turned to landscape, which is the
//  way up that display opens.
//

import XCTest

extension XCTestCase {
    /// The app's window, in the space every element's frame is measured in.
    ///
    /// Not `app.frame`, which on the iPhone Duo's inner display turned to
    /// landscape keeps the display's portrait size, 669 × 951, while the window
    /// and everything in it measure 951 × 669. Everywhere else the two are the
    /// same. `app.frame` stands in only before there is a window.
    @MainActor
    func windowFrame(of app: XCUIApplication) -> CGRect {
        let window = app.windows.firstMatch
        return window.exists ? window.frame : app.frame
    }

    /// Whether `isHittable` is wrong in `window`: on the iPhone Duo's inner
    /// display turned to landscape, and on an iPad either way up.
    ///
    /// There XCUITest answers *not hittable* for everything in the side panel,
    /// while taps and drags aimed at frames land. On the Duo it can be told
    /// from `app.frame`, which is the window's size turned back to portrait. An
    /// iPad's `app.frame` is the window's own, so it is named: measured on an
    /// iPad Pro 13-inch simulator on iOS 27.2.
    @MainActor
    func hitTestIsUnreliable(in app: XCUIApplication, window: CGRect) -> Bool {
        if UIDevice.current.userInterfaceIdiom == .pad { return true }
        let stale = app.frame
        return window.width > window.height
            && abs(stale.width - window.height) < 1
            && abs(stale.height - window.width) < 1
    }

    // MARK: - Turning the phone

    /// Turns the phone and waits for the app's window to have turned with it
    /// and come to rest.
    ///
    /// The phone is upright again when the test ends, however it ends: a
    /// simulator keeps the way up it was left in, and every other class is
    /// written for portrait.
    ///
    /// The window can be at rest while the screen in it is still moving between
    /// the sheet and the side panel, so what a test reads next is waited on.
    ///
    /// On an open iPhone Duo this fails: `XCUIDevice` does not turn the inner
    /// display, and hinge does (`Scripts/duo-pose.sh`).
    @MainActor
    func turn(
        _ app: XCUIApplication,
        to orientation: UIDeviceOrientation,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        setOrientation(orientation)
        assertWindow(of: app, is: orientation, "the app should have turned", file: file, line: line)
    }

    /// Launches with the phone upright: a run that was killed never reached its
    /// teardown.
    @MainActor
    func startUpright(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ launch: () -> XCUIApplication
    ) -> XCUIApplication {
        setOrientation(.portrait)
        let app = launch()
        assertWindow(of: app, is: .portrait, "the app should have started", file: file, line: line)
        return app
    }

    @MainActor
    private func setOrientation(_ orientation: UIDeviceOrientation) {
        // One block a turn, and only one finds the phone turned: setting the
        // way up it already has still waits for the app to be idle.
        addTeardownBlock { @MainActor in
            if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
        }
        XCUIDevice.shared.orientation = orientation
    }

    /// Asks for the same frame on two polls running: during a turn a window's
    /// frame is the box around it as it rotates, 762 × 587 on the way to
    /// 402 × 874. And asks for a window: until there is one,
    /// ``windowFrame(of:)`` answers with `app.frame`, which can say portrait
    /// whichever way up the phone is.
    @MainActor
    private func assertWindow(
        of app: XCUIApplication,
        is orientation: UIDeviceOrientation,
        _ expectation: String,
        file: StaticString,
        line: UInt
    ) {
        let window = app.windows.firstMatch
        var last: CGRect?
        let isSettled = waitUntil {
            guard window.exists else { return false }
            let frame = windowFrame(of: app)
            defer { last = frame }
            let isTurned = orientation.isPortrait ? frame.height > frame.width : frame.width > frame.height
            return isTurned && frame == last
        }
        XCTAssertTrue(
            isSettled,
            """
            \(expectation) \(orientation.isPortrait ? "upright" : "on its side"), \
            but its window measures \(windowFrame(of: app).size)
            """,
            file: file,
            line: line
        )
    }

    /// Waits for a turn to have left one element with `identifier`. The sheet
    /// and the side panel are two hosts, both up for a moment, and the copy in
    /// the one going still holds what it had, so a read before that passes
    /// whether or not the new one kept it.
    @MainActor
    func waitForOneHost(of identifier: String, in app: XCUIApplication) -> Bool {
        let copies = app.descendants(matching: .any).matching(identifier: identifier)
        return waitUntil { copies.count == 1 }
    }
}
