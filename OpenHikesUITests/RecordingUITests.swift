//
//  RecordingUITests.swift
//  OpenHikesUITests
//
//  A walk, from the first fix to the hike it becomes: starting, pausing,
//  discarding, retrying a refused save, and deciding afterwards, in *Edit
//  Route*, which line the hike keeps.
//
//  Every test here walks a trace in real time, which makes this the slow part
//  of the bundle.
//

import XCTest

nonisolated final class RecordingUITests: XCTestCase {
    /// The phase label is the only report of a pause. There is no discard
    /// button in either phase, because a recording is thrown away only as an
    /// answer to Stop's question: a mis-tap cannot lose a walk.
    @MainActor
    func testPausingAndResumingARecording() {
        let app = launchWithLocation(arguments: ["--ui-test-expanded-sheet"])
        startRecording(in: app)

        // A fix taken after Start: the one set before launch is refused as
        // older than the recording, and resuming a recording that never had a
        // point goes back to finding GPS.
        walkRecordedTrace([UITestFixture.trailheadCoordinate], in: app)
        let phase = element("recording-phase", in: app)
        XCTAssertTrue(
            phase.waitForExistence(timeout: UITestTimeout.navigation)
        )
        expectLabel(phase, contains: "Recording")
        let discard = app.buttons["Discard Recording"]
        XCTAssertFalse(
            discard.exists,
            "a running recording must not offer a one-tap way to lose it"
        )

        tapWhenReady(app.buttons["Pause"])
        expectLabel(phase, contains: "Paused")
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: UITestTimeout.navigation))
        XCTAssertFalse(discard.exists, "nor a paused one: Stop's question is where a recording is thrown away")

        tapWhenReady(app.buttons["Resume"])
        expectLabel(phase, contains: "Recording")
    }

    /// Discarding leaves no hike, no draft row and no change to the sheet's
    /// chrome.
    ///
    /// The draft is a persisted `Hike` with `isRecording` set, so the list has
    /// to be empty: that no hike was saved would be true of a discard that
    /// forgot the draft.
    ///
    /// The recording screen has a navigation bar and the sheet's root has none.
    /// A bar that stayed behind would be an empty gap above the search field,
    /// so the field is measured from the top of the sheet and not on the
    /// screen, where a different detent would move it.
    @MainActor
    func testDiscardingARecordingLeavesTheSheetChromeWhereItWas() {
        let app = launchWithLocation(arguments: ["--ui-test-expanded-sheet"])

        let search = element("map-search", in: app)
        let sheet = element("map-sheet", in: app)
        XCTAssertTrue(
            search.waitForExistence(timeout: UITestTimeout.navigation)
        )
        let restingOffset = search.frame.minY - sheet.frame.minY

        startRecording(in: app)
        pauseALine(in: app)
        discardByStopping(in: app)

        XCTAssertTrue(
            app.staticTexts["No hikes yet"]
                .waitForExistence(timeout: UITestTimeout.existence),
            "a discarded recording should leave the list as it found it"
        )
        XCTAssertTrue(
            search.waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertEqual(
            search.frame.minY - sheet.frame.minY,
            restingOffset,
            accuracy: 2,
            "a discarded recording should leave the search field where it found it"
        )
        XCTAssertEqual(
            app.navigationBars.count,
            0,
            "the sheet's own screen has no navigation bar to come back to"
        )
    }

    /// The full recording round trip: walk a trace the matcher snaps onto a
    /// bundled trail, stop, land on the saved hike, and decide in *Edit Route*,
    /// from the notice the hike carries, which line it keeps.
    @MainActor
    func testASnappedRecordingIsSavedThenCheckedInEditRoute() {
        let app = launchWithLocation(
            at: UITestFixture.reviewableTrace[0],
            arguments: ["--ui-test-expanded-sheet", "--ui-test-trail-graph=\(UITestFixture.trailGraphName)"]
        )
        startRecording(in: app)

        walkRecordedTrace(UITestFixture.reviewableTrace, in: app)
        stopRecording(named: Self.checkedHikeName, in: app)

        XCTAssertTrue(
            app.navigationBars[Self.checkedHikeName].waitForExistence(timeout: Self.saveTimeout),
            "a snapped recording should be saved at once, under the name it was given"
        )
        openRouteChecks(in: app, saying: "1 section to check")

        let keepTrail = element("review-choice-trail", in: app)
        let useGPS = element("review-choice-gps", in: app)
        XCTAssertTrue(
            keepTrail.waitForExistence(timeout: Self.matchTimeout),
            "the section the matcher moved should be offered"
        )
        XCTAssertTrue(
            useGPS.waitForExistence(timeout: UITestTimeout.navigation)
        )
        XCTAssertTrue(
            keepTrail.isSelected,
            "the matched trail is the line the hike was saved with"
        )
        let save = element("route-trim-save", in: app)
        XCTAssertFalse(save.isEnabled, "nothing is changed yet")

        scrollToTap(useGPS, in: app)
        XCTAssertTrue(
            waitUntilSelected(useGPS),
            "tapping a choice should move the checkmark to it"
        )
        XCTAssertFalse(keepTrail.isSelected)
        XCTAssertTrue(waitUntil { save.isEnabled }, "an answer changed is something to save")
        save.tap()

        XCTAssertTrue(
            app.navigationBars[Self.checkedHikeName].waitForExistence(timeout: Self.saveTimeout),
            "a save goes back to the hike"
        )
        expectTheAnswerWasKept(in: app)
    }

    /// The notice is gone, and *Edit Route* opens on the answer with the saved
    /// line kept to go back to.
    @MainActor
    private func expectTheAnswerWasKept(in app: XCUIApplication) {
        XCTAssertTrue(
            element("hike-route-check", in: app).waitForNonExistence(timeout: UITestTimeout.navigation),
            "a hike that has been answered for stops asking"
        )
        openEditRoute(in: app)
        XCTAssertTrue(
            waitUntilSelected(element("review-choice-gps", in: app)),
            "the answer is kept with the hike"
        )
        XCTAssertTrue(
            element("route-trim-revert", in: app).waitForExistence(timeout: UITestTimeout.navigation),
            "and the line it was saved with is kept to go back to"
        )
    }

    /// A walk that crosses two trails has a section for each, and *Looks Good*
    /// answers for both without changing the line.
    @MainActor
    func testATwoTrailWalkKeepsBothSectionsUntilItLooksGood() {
        let app = launchWithLocation(
            at: UITestMultiSectionFixture.trace[0],
            arguments: ["--ui-test-expanded-sheet", "--ui-test-trail-graph=" + UITestMultiSectionFixture.trailGraphName]
        )
        startRecording(in: app)

        walkRecordedTrace(UITestMultiSectionFixture.trace, in: app)
        stopRecording(named: Self.checkedHikeName, in: app)

        XCTAssertTrue(
            app.navigationBars[Self.checkedHikeName].waitForExistence(timeout: Self.saveTimeout),
            "a walk over two trails should be saved at once"
        )
        openRouteChecks(in: app, saying: "2 sections to check")

        let trails = app.buttons.matching(identifier: "review-choice-trail")
        XCTAssertTrue(
            trails.firstMatch.waitForExistence(timeout: Self.matchTimeout),
            "the sections should be offered"
        )
        XCTAssertEqual(trails.count, 2, "a second section is what this walk was recorded to produce")
        XCTAssertFalse(element("route-trim-revert", in: app).exists, "a question kept is not an edit")

        scrollToTap(element("route-checks-confirm", in: app), in: app, attempts: 12)

        XCTAssertTrue(
            app.navigationBars[Self.checkedHikeName].waitForExistence(timeout: Self.saveTimeout),
            "Looks Good goes back to the hike"
        )
        XCTAssertTrue(
            element("hike-route-check", in: app).waitForNonExistence(timeout: UITestTimeout.navigation),
            "and the hike stops asking"
        )
    }

    /// `--ui-test-fail-first-save` refuses exactly one write, the save that
    /// ends a recording, so the retry has something to succeed at.
    @MainActor
    func testRetryingASaveThatFailedOnce() {
        let app = launchWithLocation(
            at: UITestFixture.reviewableTrace[0],
            arguments: ["--ui-test-expanded-sheet", "--ui-test-fail-first-save"]
        )
        startRecording(in: app)

        walkRecordedTrace(UITestFixture.reviewableTrace, in: app)
        stopRecording(named: Self.checkedHikeName, in: app)

        let retry = element("recording-retry-save", in: app)
        XCTAssertTrue(
            retry.waitForExistence(timeout: Self.saveTimeout),
            "a refused save should offer the walk back, not drop it"
        )
        retry.tap()

        XCTAssertTrue(
            app.navigationBars[Self.checkedHikeName]
                .waitForExistence(timeout: Self.saveTimeout),
            "the retry should save the hike the first attempt could not"
        )
    }

    /// Reading the saved line and its trace back is slow on a cold simulator.
    private static let matchTimeout: TimeInterval = 30
    /// Matching a trace is slow on a cold simulator, and saving writes the
    /// route and its widget payload.
    private static let saveTimeout: TimeInterval = 20
    private static let checkedHikeName = "Checked Route"
}

// The two discard tests' steps.
extension RecordingUITests {
    /// How many of the fixture trail's points make a line worth asking about.
    private static let discardedLineLength = 3

    /// Walks a short line and pauses it. With no line, Stop would end the
    /// recording without asking.
    @MainActor
    func pauseALine(in app: XCUIApplication) {
        walkRecordedTrace(Array(UITestFixture.trailPoints.prefix(Self.discardedLineLength)), in: app)
        tapWhenReady(app.buttons["Pause"])
        expectLabel(element("recording-phase", in: app), contains: "Paused")
    }

    /// Throws the recording away the one way there is: Stop, the name alert's
    /// *Discard Recording*, and the question that follows. Its confirming
    /// button has the title of the one just tapped, so it is found in the
    /// question.
    @MainActor
    func discardByStopping(in app: XCUIApplication) {
        tapWhenReady(app.buttons["Stop"])
        let prompt = app.alerts["Name Your Hike"]
        XCTAssertTrue(prompt.waitForExistence(timeout: UITestTimeout.navigation))
        prompt.buttons["Discard Recording"].tap()
        let question = app.alerts["Discard this recording?"]
        XCTAssertTrue(
            question.waitForExistence(timeout: UITestTimeout.navigation),
            "discarding should ask before throwing a walk away"
        )
        question.buttons["Discard Recording"].tap()
    }
}
