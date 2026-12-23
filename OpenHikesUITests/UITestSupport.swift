//
//  UITestSupport.swift
//  OpenHikesUITests
//
//  What every class in this bundle starts from: the fixtures and launch
//  arguments the app is driven with, and the waits, lookups and gestures that a
//  bare XCUITest call gets wrong.
//

import CoreLocation
import XCTest

/// The bundled fixtures UI automation drives the app with, and the numbers
/// that make a simulated walk believable to ``RecordingFixPolicy``.
nonisolated enum UITestFixture {
    /// Imported through `--ui-test-import-gpx`.
    static let gpxName = "ThumseeLoopFast"
    /// The title the fixture GPX imports under.
    static let importedHikeTitle = "Thumsee Loop (fast, simulated)"
    /// Matched against through `--ui-test-trail-graph`, so a section to check
    /// does not depend on reaching Overpass.
    static let trailGraphName = "ThumseeRidgePath"

    /// Slow enough that a 22 m step reads as a walk rather than a sprint the
    /// recorder would reject.
    static let paceSeconds: TimeInterval = 4
    static let simulatedAltitude: CLLocationDistance = 535
    static let simulatedAccuracy: CLLocationAccuracy = 5

    /// The trace `OpenHikesUITests` records, east of the bundled trail, which
    /// runs due north along one longitude.
    /// Mirrors `UITestRecordingFixture` in `OpenHikesTests`, which asserts that
    /// it snaps onto the bundled graph and makes exactly one section to review.
    /// This bundle runs out of process and cannot import the app, so the
    /// numbers are written twice.
    static let traceLongitude = 12.83180
    static let traceStartLatitude = 47.71840
    static let traceMiddleLatitude = 47.71860
    static let traceEndLatitude = 47.71880

    static var reviewableTrace: [CLLocationCoordinate2D] {
        [traceStartLatitude, traceMiddleLatitude, traceEndLatitude]
            .map(coordinate(atLatitude:))
    }

    static func coordinate(
        atLatitude latitude: CLLocationDegrees
    ) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: traceLongitude)
    }

    /// A fix on the fixture trail, for a test that only needs the app to know
    /// where it is.
    static let trailheadLatitude = 47.718420
    static let trailheadLongitude = 12.831774
    static let trailheadCoordinate = CLLocationCoordinate2D(
        latitude: trailheadLatitude,
        longitude: trailheadLongitude
    )

    // swiftlint:disable no_magic_numbers
    /// The fixture GPX's own first, sixth, seventh, eighth, ninth and tenth
    /// `<trkpt>`s, 30 to 50 m apart, so each is on the trail and extends a
    /// walk's coverage. The first four span 116 m, past the 100 m a walk needs
    /// to be kept.
    ///
    /// A follow has no speed gate, unlike `RecordingFixPolicy`, so the pace
    /// between them only has to outlast `LocationManager`'s one publish a
    /// second.
    static let trailPoints = [
        trailheadCoordinate,
        CLLocationCoordinate2D(latitude: 47.718598, longitude: 12.831420),
        CLLocationCoordinate2D(latitude: 47.718823, longitude: 12.831149),
        CLLocationCoordinate2D(latitude: 47.719219, longitude: 12.830877),
        CLLocationCoordinate2D(latitude: 47.719317, longitude: 12.830874),
        CLLocationCoordinate2D(latitude: 47.719474, longitude: 12.830948),
    ]
    // swiftlint:enable no_magic_numbers

    /// A fix a kilometre north of the trailhead: far enough that no leg of
    /// the fixture trail is within the follow threshold, so a launch that
    /// starts here has a hike open and no walk started.
    static let offTrailCoordinate = CLLocationCoordinate2D(
        latitude: trailheadLatitude + offTrailOffsetDegrees,
        longitude: trailheadLongitude
    )
    /// About 1.1 km of latitude.
    private static let offTrailOffsetDegrees = 0.01
}

/// The two-trail walk that is saved with two sections to check.
///
/// One section is all ``UITestFixture/reviewableTrace`` can make. Two need a
/// walk that snaps, then wanders far enough from any trail for the matcher to
/// leave it alone, then snaps onto a second trail.
///
/// Mirrors `UITestMultiSectionFixture` in `OpenHikesTests`, which asserts that
/// these numbers make exactly two sections.
nonisolated enum UITestMultiSectionFixture {
    /// Two disconnected trails, 255 m apart, matched against through
    /// `--ui-test-trail-graph`.
    static let trailGraphName = "ThumseeTwinPaths"
    static let longitude = 12.83180
    static let startLatitude = 47.71840
    /// 22 m per step, which at the four-second pace is a walk rather than a
    /// sprint ``RecordingFixPolicy`` turns down.
    static let latitudeStep = 0.0002
    static let fixCount = 17

    static var trace: [CLLocationCoordinate2D] {
        (0..<fixCount).map { index in
            CLLocationCoordinate2D(
                latitude: startLatitude + latitudeStep * Double(index),
                longitude: longitude
            )
        }
    }
}

/// The tagged graph behind the hike detail screen's Surface and Difficulty
/// sections.
///
/// Both are drawn only once OpenStreetMap has answered for the route, which a
/// test may not depend on. The graph is the imported GPX's own geometry, tagged
/// in three stretches, so there are shares to assert on.
///
/// Mirrors `UITestTrailTagFixture` in `OpenHikesTests`, which pins them.
nonisolated enum UITestTrailTagFixture {
    static let trailGraphName = "ThumseeLoopTrails"
    /// Part of the share list the difficulty bar speaks as its value: any one
    /// graded stretch shows that it describes real tags.
    static let spokenDifficulty = "Hiking"
    static let spokenSurface = "Gravel"
}

// MARK: - Launching

extension XCTestCase {
    /// Builds the app with `--ui-testing` set, which selects the in-memory
    /// store and the isolated defaults.
    ///
    /// Not launched here, because a caller that sets `launchEnvironment` has to
    /// do it first: a test plan's environment reaches the runner, not the app.
    @MainActor
    func makeApp(arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"] + arguments
        return app
    }

    /// Launches and waits for the foreground. `launch()` can return before the
    /// app is there to be queried, and a query that early fails with
    /// `kAXErrorServerNotFound`.
    @MainActor
    @discardableResult func launch(
        _ app: XCUIApplication,
        timeout: TimeInterval = UITestTimeout.launch
    ) -> XCUIApplication {
        FirstLaunchOfTheRun.absorbInstall()
        app.launch()
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: timeout),
            "the app never reached the foreground after launch"
        )
        return app
    }

    /// The common case: build and launch in one step.
    @MainActor
    @discardableResult func launchApp(arguments: [String] = []) -> XCUIApplication {
        launch(makeApp(arguments: arguments))
    }
}

/// How long to wait for something. Long enough for a cold simulator on a
/// machine running several clones, where an app in the foreground can still be
/// seconds from drawing its first screen, so what a test asks for first gets
/// `trace`. A wait that is met costs none of the rest.
nonisolated enum UITestTimeout {
    static let launch: TimeInterval = 30
    static let existence: TimeInterval = 15
    static let navigation: TimeInterval = 10
    static let trace: TimeInterval = 40
    /// For asserting that something is **not** there.
    ///
    /// Short, because a wait for an absence pays all of it on the happy path.
    /// It still has to outlast a screen settling.
    static let brief: TimeInterval = 2
    /// How often ``XCTestCase/waitUntil(timeout:_:)`` asks again. Every query
    /// crosses to the app and back, so asking faster only adds to the load.
    static let pollInterval: TimeInterval = 0.25
}

// MARK: - Waiting

/// How an element's text reads in a failure message, which has to tell a wrong
/// text from an element that was never there.
private func quoted(_ text: String?) -> String {
    guard let text else { return "<absent>" }
    return "\"\(text)\""
}

/// What a caller said the assertion was for, ahead of what was observed.
func prefixed(_ message: String) -> String {
    message.isEmpty ? "" : message + " — "
}

extension XCTestCase {
    /// The bundle's poll loop, for anything that is not plain existence. It
    /// asks once more after the deadline, or a change that landed within the
    /// last interval would still be reported as a timeout.
    @MainActor
    func waitUntil(
        timeout: TimeInterval = UITestTimeout.navigation,
        _ condition: () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: UITestTimeout.pollInterval)
        }
        return condition()
    }

    /// Waits for what an element *says* to contain `text`, and fails naming
    /// what it said instead.
    ///
    /// Existence and content are two events: a phase label, a badge or a
    /// progress summary is drawn after its element is in the tree, so `.label`
    /// read right after `waitForExistence` loses that race on a busy machine.
    @MainActor
    @discardableResult func expectLabel(
        _ element: XCUIElement,
        contains text: String,
        _ message: String = "",
        timeout: TimeInterval = UITestTimeout.navigation,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let matched = waitUntil(timeout: timeout) {
            element.exists && element.label.contains(text)
        }
        XCTAssertTrue(
            matched,
            """
            \(prefixed(message))no label contained "\(text)"; \
            it read \(quoted(element.exists ? element.label : nil))
            """,
            file: file,
            line: line
        )
        return matched
    }

    /// Polls an element's value until it differs from `previous`, so a fix is
    /// waited on by the row it moves rather than by a duration.
    @MainActor
    func waitUntilValueChanges(
        from previous: String?,
        on element: XCUIElement,
        timeout: TimeInterval = UITestTimeout.navigation
    ) -> Bool {
        waitUntil(timeout: timeout) {
            element.exists && (element.value as? String) != previous
        }
    }

    /// Polls an element's label until it differs from `previous`, for a control
    /// where nothing else changes.
    @MainActor
    func waitUntilLabelChanges(
        from previous: String,
        on element: XCUIElement,
        timeout: TimeInterval = UITestTimeout.navigation
    ) -> Bool {
        waitUntil(timeout: timeout) {
            element.exists && element.label != previous
        }
    }
}

// MARK: - Element lookup

extension XCTestCase {
    /// Identifier lookup across every element type: the app's identifiers land
    /// on buttons, static texts, sliders and containers alike.
    @MainActor
    func element(
        _ identifier: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: identifier)
            .firstMatch
    }

    /// A hike's row in the sheet.
    ///
    /// ``HikeRow`` is one combined accessibility element, so its title is not a
    /// static text of its own: the row is matched by the label it leads with.
    @MainActor
    func hikeRow(
        titled title: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "hike-row")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title))
            .firstMatch
    }

    @MainActor
    @discardableResult func awaitHikeRow(
        titled title: String,
        in app: XCUIApplication,
        timeout: TimeInterval = UITestTimeout.existence
    ) -> XCUIElement {
        let row = hikeRow(titled: title, in: app)
        XCTAssertTrue(
            row.waitForExistence(timeout: timeout),
            "the hike \"\(title)\" should be listed in the sheet"
        )
        return row
    }

    /// A photo tile in a hike's gallery, by the position it reports. Its
    /// identifier is the photo's UUID, made at import, which a test cannot
    /// know.
    @MainActor
    func photoTile(
        at index: Int,
        of count: Int,
        in app: XCUIApplication
    ) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format: "label BEGINSWITH %@",
                    "Photo \(index) of \(count)"
                )
            )
            .firstMatch
    }

    /// Opens the fixture hike and waits for its detail view to be pushed.
    @MainActor
    func openHikeDetail(
        in app: XCUIApplication,
        titled title: String = UITestFixture.importedHikeTitle
    ) {
        awaitHikeRow(titled: title, in: app).tap()
        XCTAssertTrue(
            app.navigationBars[title]
                .waitForExistence(timeout: UITestTimeout.navigation),
            "tapping a hike row should push its detail view"
        )
    }

    /// From an open hike detail, pushes its *Route Style* screen — the
    /// line's colour, border, width and pattern.
    @MainActor
    func openRouteStyle(in app: XCUIApplication) {
        scrollToTap(element("route-style-row", in: app), in: app, attempts: 10)
        XCTAssertTrue(
            app.navigationBars["Route Style"]
                .waitForExistence(timeout: UITestTimeout.navigation),
            "the Route Style row should push its screen"
        )
    }
}

// MARK: - Gestures

extension XCTestCase {
    /// Taps a control that may be below the fold, which at the half height most
    /// of these screens open at is most of them.
    @MainActor
    func scrollToTap(
        _ target: XCUIElement,
        in app: XCUIApplication,
        timeout: TimeInterval = UITestTimeout.existence,
        attempts: Int = 5
    ) {
        XCTAssertTrue(target.waitForExistence(timeout: timeout))
        scrollIntoView(target, in: app, attempts: attempts)
        target.tap()
    }

    /// Whether `target` can be aimed at, which `isHittable` alone does not say.
    /// XCUITest clamps an element's hit point into the part of it on screen, so
    /// a row hanging off the bottom edge by all but a few points answers yes,
    /// while a `coordinate(withNormalizedOffset:)` tap is computed from the
    /// whole frame, lands outside the window and does nothing. So its center
    /// has to be on screen too.
    ///
    /// On screen means in the window (``windowFrame(of:)``), and the center in
    /// the window is the whole test where `isHittable` cannot be believed: see
    /// ``hitTestIsUnreliable(in:window:)``.
    @MainActor
    func isReachable(_ target: XCUIElement, in app: XCUIApplication) -> Bool {
        guard target.exists else { return false }
        let frame = target.frame
        let window = windowFrame(of: app)
        guard window.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
        return hitTestIsUnreliable(in: app, window: window) || target.isHittable
    }

    /// The screen's scrolling container, whichever kind SwiftUI built it from.
    /// Falls back to the application itself, which accepts the same swipe.
    ///
    /// The tallest of them, not the first: a screen can carry a row that
    /// scrolls sideways inside the one that scrolls down, and a vertical swipe
    /// on that row moves nothing.
    ///
    /// Measured through a snapshot, which throws when the element has gone, and
    /// not through `frame`, which fails the test: the list a push is replacing
    /// can leave the tree between being found and being measured. `exists`
    /// comes first, because a snapshot of an element that is not there waits
    /// two seconds before it throws.
    @MainActor
    func scrollContainer(in app: XCUIApplication) -> XCUIElement {
        let measured = [app.scrollViews, app.collectionViews, app.tables]
            .map(\.firstMatch)
            .filter(\.exists)
            .compactMap { found in (try? found.snapshot()).map { (element: found, height: $0.frame.height) } }
        return measured.max { $0.height < $1.height }?.element ?? app
    }

    /// Scrolls looking for something that may not be on the screen yet.
    ///
    /// ``scrollIntoView(_:in:attempts:)`` is for a target that only has to be
    /// reached. A section that appears once an analysis or a download finishes
    /// can arrive late, and above where the search has scrolled to, so this
    /// turns round every few swipes.
    ///
    /// It goes on until the deadline or until one sweep there and back is done,
    /// whichever is later: a pass takes about a second on a quiet machine and
    /// about five on a loaded CI runner, where the time alone would buy three
    /// swipes.
    @MainActor
    @discardableResult func scrollUntilVisible(
        _ target: XCUIElement,
        in app: XCUIApplication,
        timeout: TimeInterval = UITestTimeout.existence
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var swipes = 0
        while Date() < deadline || swipes < Self.swipesPerSweep * 2 {
            if isReachable(target, in: app) { return true }
            let container = scrollContainer(in: app)
            if swipes % (Self.swipesPerSweep * 2) < Self.swipesPerSweep {
                container.swipeUp()
            } else {
                container.swipeDown()
            }
            swipes += 1
        }
        return isReachable(target, in: app)
    }

    /// Far enough to cross a hike's detail screen.
    private static let swipesPerSweep = 4
    /// A spot nothing in the app answers: the status bar, left of the Dynamic
    /// Island. The middle of the screen is the sheet's grabber, which expands
    /// the sheet and fades out the map's buttons.
    private static let inertStatusBarX: CGFloat = 0.2
    private static let inertStatusBarY: CGFloat = 0.03

    /// Polls a selection trait, because the write goes through SwiftData and
    /// back out through SwiftUI.
    @MainActor
    func waitUntilSelected(
        _ target: XCUIElement,
        timeout: TimeInterval = UITestTimeout.navigation
    ) -> Bool {
        waitUntil(timeout: timeout) { target.isSelected }
    }

    /// Selects a segment of a segmented picker, tapping again only while the
    /// selection has not happened.
    ///
    /// **In dark appearance the first synthesized tap on a segmented picker is
    /// lost**: the glass thumb swells under it and the selection stays where it
    /// was. Each further tap waits for the one before it to show its effect, so
    /// a tap that landed is never answered with another.
    @MainActor
    func tapUntilSelected(
        _ segment: XCUIElement,
        timeout: TimeInterval = UITestTimeout.navigation
    ) -> Bool {
        waitUntil(timeout: timeout) {
            if segment.isSelected { return true }
            segment.tap()
            return segment.isSelected
        }
    }

    /// Taps a control once it is there, for anything that appears in response
    /// to the step before. `tap()` does no waiting of its own: asked too early
    /// it fails with "No matches found".
    /// ``scrollToTap(_:in:timeout:attempts:)`` is for a control that also has
    /// to be brought into reach.
    @MainActor
    func tapWhenReady(
        _ target: XCUIElement,
        timeout: TimeInterval = UITestTimeout.navigation,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard target.waitForExistence(timeout: timeout) else {
            XCTFail("the control to tap never appeared", file: file, line: line)
            return
        }
        target.tap()
    }
}

// MARK: - Recording, dialogs and text

extension XCTestCase {
    /// Taps where nothing in the app answers. An interruption monitor waits for
    /// an event, so this is what hands it the prompt a launch has just raised.
    @MainActor
    func answerLaunchPrompt(in app: XCUIApplication) {
        let statusBar = CGVector(dx: Self.inertStatusBarX, dy: Self.inertStatusBarY)
        app.coordinate(withNormalizedOffset: statusBar).tap()
    }

    /// Starts a recording from the map's record button and waits for the
    /// recording screen, answering the launch's location prompt first.
    ///
    /// `endingWalk` answers the menu the button opens instead of recording
    /// while a walk is under way: a hiker walks or records, never both.
    @MainActor
    func startRecording(in app: XCUIApplication, endingWalk: Bool = false) {
        answerLaunchPrompt(in: app)
        let recordButton = element("record-hike-button", in: app)
        XCTAssertTrue(
            recordButton.waitForExistence(timeout: UITestTimeout.navigation)
        )
        recordButton.tap()
        if endingWalk {
            let endAndRecord = app.buttons["End Hike and Record"]
            XCTAssertTrue(endAndRecord.waitForExistence(timeout: UITestTimeout.existence))
            endAndRecord.tap()
        }
        XCTAssertTrue(
            app.navigationBars["Record Hike"]
                .waitForExistence(timeout: UITestTimeout.navigation)
        )
    }

    /// Confirms a destructive `confirmationDialog` by the title of its
    /// confirming button.
    ///
    /// Found inside the presentation: the confirming button carries the title
    /// of the one that raised it, and a plain lookup resolves to whichever the
    /// tree lists first. `failureMessage` is what a missing question reads as.
    @MainActor
    func confirmDestructive(
        _ title: String,
        in app: XCUIApplication,
        failureMessage: String
    ) {
        for container in [app.sheets, app.alerts] {
            let presented = container.firstMatch
            guard presented.waitForExistence(timeout: UITestTimeout.navigation)
            else { continue }
            let confirm = presented.buttons[title]
            guard confirm.waitForExistence(timeout: UITestTimeout.navigation)
            else { continue }
            confirm.tap()
            return
        }
        XCTFail(failureMessage)
    }

    /// Taps whatever the current screen's back button is.
    ///
    /// Addressed by position: a back button is labelled with the screen behind
    /// it, and with nothing over the map.
    @MainActor
    func popScreen(in app: XCUIApplication) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(
            back.waitForExistence(timeout: UITestTimeout.navigation),
            "the pushed screen should offer a way back"
        )
        back.tap()
    }

    /// Replaces everything in a text field, retrying the select-all a busy
    /// machine drops.
    ///
    /// Three taps select everything only when the system reads them as one
    /// gesture. On a busy machine they can be three carets, and the new name is
    /// then inserted into the old one. So what is trusted is what the field
    /// holds, and a gesture that did not take is made again.
    ///
    /// Not for emptying a field: an empty one reads back its placeholder, so a
    /// clear cannot be told from a fill.
    @MainActor
    @discardableResult func replaceText(
        of field: XCUIElement,
        with text: String,
        timeout: TimeInterval = UITestTimeout.navigation
    ) -> Bool {
        waitUntil(timeout: timeout) {
            if field.value as? String == text { return true }
            field.tap(withNumberOfTaps: 3, numberOfTouches: 1)
            field.typeText(text)
            return field.value as? String == text
        }
    }

    /// Confirms an edit with the keyboard's own return key.
    ///
    /// For a field whose screen has no keyboard toolbar, as the hike title's
    /// has not (`HikeTitleEditor`): ``commitKeyboardEdit(in:)`` would spend its
    /// whole timeout there looking for a *Done* that never comes.
    @MainActor
    func submitKeyboardEdit(in app: XCUIApplication) {
        app.typeText("\n")
    }

    /// Confirms an edit through the keyboard's own Done button, falling back
    /// to a return key.
    ///
    /// The toolbar's button calls the commit itself, where a newline needs a
    /// submit action on the field and lands on whatever has focus. For a screen
    /// with no such button there is ``submitKeyboardEdit(in:)``.
    @MainActor
    func commitKeyboardEdit(in app: XCUIApplication) {
        let toolbarDone = app.toolbars.buttons["keyboard-done"]
        if toolbarDone.waitForExistence(timeout: UITestTimeout.navigation) {
            toolbarDone.tap()
            return
        }
        app.typeText("\n")
    }

    /// Stops a recording and names it, which is where every walk this bundle
    /// records ends: the save follows at once.
    @MainActor
    func stopRecording(named name: String, in app: XCUIApplication) {
        app.buttons["Stop"].tap()
        let namePrompt = app.alerts["Name Your Hike"]
        XCTAssertTrue(
            namePrompt.waitForExistence(timeout: UITestTimeout.navigation)
        )
        let field = namePrompt.textFields.firstMatch
        XCTAssertTrue(
            field.waitForExistence(timeout: UITestTimeout.navigation)
        )
        field.tap()
        // The prompt opens holding a suggested name, so this replaces it.
        XCTAssertTrue(
            replaceText(of: field, with: name),
            "the name field should hold \"\(name)\", said "
                + "\"\(field.value as? String ?? "")\""
        )
        namePrompt.buttons["Save"].tap()
    }
}

// MARK: - Evidence

extension XCTestCase {
    /// Keeps a picture of the screen in the result bundle, pass or fail, so a
    /// run can be looked at as well as read.
    @MainActor
    func keepScreenshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
