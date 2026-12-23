//
//  CommunityUITests+ShareForm.swift
//  OpenHikesUITests
//
//  The share form, which did not fit in the class it belongs to: correcting
//  the hike's name, leaving a photograph out, on the form or in its gallery,
//  and the refusal a hike that cannot be shared gets in place of both.
//
//  Not a second test class — SwiftLint's `single_test_class` forbids that, and
//  a new class would also have to be added to the list of functional classes
//  `Scripts/run-ui-tests.sh` names. An extension keeps both facts unchanged:
//  these are `CommunityUITests` methods, and `--suite CommunityUITests` still
//  selects them.
//
//  Renaming the hike and striking a photograph off the form are asserted
//  somewhere else — the detail screen's title, the hike's own gallery —
//  because what #389 asked for is that these edits belong to the *hike* rather
//  than to the copy that goes public. An assertion read back out of the field
//  it was typed into would prove only that the keyboard works.
//

import XCTest

extension CommunityUITests {
    /// Where to tap a text field to put the caret after the text already in
    /// it: at the trailing edge rather than the middle, which is where a plain
    /// `tap()` lands.
    private static let fieldTrailingFraction = 0.95
    private static let fieldMiddleFraction = 0.5
    private static let trailingEdgeOfAField = CGVector(
        dx: fieldTrailingFraction,
        dy: fieldMiddleFraction
    )

    /// Renaming a hike from the share form, which renames the hike.
    ///
    /// The point of the field is that a hiker about to publish "Morning walk"
    /// is the likeliest person to want it fixed — and #389 asked for the fix
    /// to be theirs to keep, not just the strangers'. So the assertion is made
    /// on the detail screen *after cancelling*: what has to be true is that the
    /// hike was renamed, and that it was renamed whether or not the share
    /// went ahead.
    @MainActor
    func testRenamingOnTheShareFormRenamesTheHike() {
        let app = launchCommunity(
            scenario: .seeded,
            extraArguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"]
        )
        openHikeDetail(in: app)
        let renamed = "Thumsee, the long way round"

        tapWhenReady(element("community-share-button", in: app))
        let field = element("community-share-title", in: app)
        XCTAssertTrue(
            field.waitForExistence(timeout: UITestTimeout.existence),
            "the share sheet should offer the hike's name for correction"
        )
        XCTAssertEqual(
            field.value as? String,
            UITestFixture.importedHikeTitle,
            "the field should open on what the hike is already called"
        )
        // Tapped at the trailing edge rather than in the middle. A tap puts
        // the caret where it landed, and this field opens already full — so a
        // centre tap drops the caret into the middle of the existing name and
        // the deletes below eat half of it, leaving a title that is neither
        // the old one nor the new one.
        field.coordinate(withNormalizedOffset: Self.trailingEdgeOfAField).tap()
        // A character at a time, the way `CommunityReviewUITests` clears the
        // reviewer's copy of this field: what somebody does to a bad title is
        // replace it, and a long press racing a callout menu is a flake this
        // assertion does not need.
        field.typeText(
            String(
                repeating: XCUIKeyboardKey.delete.rawValue,
                count: UITestFixture.importedHikeTitle.count
            )
        )
        field.typeText(renamed)
        // Asserted before leaving, so a failure below says which half broke:
        // the typing, or the commit that is supposed to carry it to the hike.
        XCTAssertEqual(
            field.value as? String,
            renamed,
            "the field should hold the replacement before the sheet is dismissed"
        )
        // Cancelled rather than shared, for the reason the notes test cancels:
        // the name belongs to the walk, so thinking better of publishing must
        // not throw away the correction.
        app.buttons["community-send-dismiss"].tap()

        XCTAssertTrue(
            app.navigationBars[renamed].waitForExistence(timeout: UITestTimeout.navigation),
            "the hike's own screen should show the name typed on the share form"
        )
    }

    /// Leaving a photograph out of a share without deleting it from the hike.
    ///
    /// The count row is what the test watches rather than the tile's
    /// appearance: striking one off is drawn as a glyph and an opacity, and
    /// what actually matters is the number that will be uploaded — which is
    /// worked out again on every tap, because the cap means taking one out
    /// can let another in. The disk is asked once for the photographs the
    /// form offers, and again only when those change, never for a tap.
    @MainActor
    func testStrikingAPhotoOffTheShareFormLeavesItBehind() {
        let app = launchCommunity(
            scenario: .seeded,
            extraArguments: [
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-photos=2",
            ]
        )
        openHikeDetail(in: app)

        tapWhenReady(element("community-share-button", in: app))
        let count = element("community-share-photo-count", in: app)
        XCTAssertTrue(
            count.waitForExistence(timeout: UITestTimeout.existence),
            "the share sheet should say how many photographs go"
        )
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { count.value as? String == "2" },
            "both seeded photographs should start out included"
        )

        let tile = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "community-share-photo-tile-"))
            .firstMatch
        tapWhenReady(tile)

        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { count.value as? String == "1" },
            "striking one off should take it out of what gets shared"
        )

        // And it is still the hike's photograph: leaving one out of a share is
        // not a deletion, which is the whole difference #389 asked for.
        app.buttons["community-send-dismiss"].tap()
        XCTAssertTrue(
            photoTile(at: 2, of: 2, in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the hike should still have both pictures in its own gallery"
        )
    }

    /// Looking at the share form's photographs full-screen, and choosing there.
    ///
    /// The gallery writes the form's own set rather than a copy, so the count
    /// row the previous test watches is what proves it: a picture struck off
    /// on its page is one fewer on the form the hiker goes back to, and the
    /// strip's own tile says which.
    @MainActor
    func testTheShareFormsGalleryChoosesWhatGetsShared() {
        let app = launchCommunity(
            scenario: .seeded,
            extraArguments: [
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-photos=3",
            ]
        )
        openHikeDetail(in: app)

        tapWhenReady(element("community-share-button", in: app))
        let count = element("community-share-photo-count", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { count.value as? String == "3" },
            "all three seeded photographs should start out included"
        )

        scrollToTap(element("community-share-view-photos", in: app), in: app)
        XCTAssertTrue(
            app.navigationBars["1 of 3"].waitForExistence(timeout: UITestTimeout.navigation),
            "View Photos should open the gallery at the first photograph"
        )

        app.buttons["Next photo"].tap()
        XCTAssertTrue(app.navigationBars["2 of 3"].waitForExistence(timeout: UITestTimeout.navigation))
        let toggle = element("community-share-photo-toggle", in: app)
        tapWhenReady(toggle)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) {
                (toggle.label as String).hasSuffix("not shared")
            },
            "the page's own control should say the picture is now left out"
        )
        let bar = app.navigationBars["2 of 3"]
        XCTAssertTrue(
            bar.staticTexts["2 of 3 shared"].waitForExistence(timeout: UITestTimeout.navigation),
            "the bar's tally should drop, on the page the hiker is still on"
        )

        toggle.tap()
        XCTAssertTrue(
            bar.staticTexts["3 of 3 shared"].waitForExistence(timeout: UITestTimeout.navigation),
            "putting the picture back should bring the tally back"
        )
        XCTAssertFalse((toggle.label as String).hasSuffix("not shared"))

        toggle.tap()
        XCTAssertTrue(bar.staticTexts["2 of 3 shared"].waitForExistence(timeout: UITestTimeout.navigation))
        app.navigationBars["2 of 3"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) { count.value as? String == "2" },
            "the picture struck off in the gallery should be off the form too"
        )
        let leftOut = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND label ENDSWITH %@",
                "community-share-photo-tile-",
                "not shared"
            )
        )
        XCTAssertEqual(leftOut.count, 1, "the strip should show that one picture, and no other, as left out")
    }

    /// A walk too short to share is told so, and asked for nothing.
    @MainActor
    func testAHikeTooShortToShareIsToldSoAndAskedNothing() {
        // Without the location `launchCommunity` turns on: a permission prompt
        // would stand over the notice this import raises, that not every one
        // of the fixture's places was kept.
        let app = launchApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-community=\(SeededCommunityScenario.seeded.rawValue)",
                "--ui-test-import-gpx=ThumseeCrowdedPlaces",
            ]
        )
        tapWhenReady(app.alerts["Not Every Place Was Imported"].buttons["OK"])
        openHikeDetail(in: app, titled: "Thumsee Crowded Places")

        tapWhenReady(element("community-share-button", in: app))
        assertTheFormIsRefused(in: app)
        XCTAssertFalse(
            element("community-share-contribute", in: app).exists,
            "a short walk has no listed trail for its photographs to go on"
        )
    }

    /// A walk of a trail already sent keeps the offer to add its photographs,
    /// and the notes it had.
    ///
    /// This refusal needs the other hikes' lines, so it can arrive after the
    /// form has been drawn.
    @MainActor
    func testARetracedTrailOffersOnlyItsPhotographs() {
        let shared = "Seeded Trail 1"
        let notes = "Boggy after the second bridge."
        let app = launchCommunity(
            scenario: .published,
            extraArguments: [
                "--ui-test-import-gpx=\(UITestFixture.gpxName)",
                "--ui-test-seed-hikes=1",
                "--ui-test-seed-photos=2",
            ]
        )

        // Nothing has been shared yet, so the form is still there to write on.
        openHikeDetail(in: app)
        tapWhenReady(element("community-share-button", in: app))
        let field = element("community-share-notes", in: app)
        tapWhenReady(field)
        field.typeText(notes)
        app.buttons["community-send-dismiss"].tap()
        popScreen(in: app)

        openHikeDetail(in: app, titled: shared)
        tapWhenReady(element("community-share-button", in: app))
        tapWhenReady(element("community-share-confirm", in: app))
        XCTAssertTrue(
            element("community-share-sent", in: app).waitForExistence(timeout: UITestTimeout.existence)
        )
        app.buttons["community-send-dismiss"].tap()
        // Opening the hike again is what asks whether it has been published.
        popScreen(in: app)
        openHikeDetail(in: app, titled: shared)
        let shareButton = element("community-share-button", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) { shareButton.label == "Published to the community" },
            "the first hike should be published before the second can retrace it"
        )
        popScreen(in: app)

        openHikeDetail(in: app)
        tapWhenReady(element("community-share-button", in: app))
        assertTheFormIsRefused(in: app)

        tapWhenReady(element("community-share-contribute", in: app))
        let target = element("community-photos-target", in: app)
        XCTAssertTrue(
            target.waitForExistence(timeout: UITestTimeout.existence),
            "the offer should open the form that sends only photographs"
        )
        app.buttons["community-send-dismiss"].firstMatch.tap()
        XCTAssertTrue(waitUntil(timeout: UITestTimeout.navigation) { !target.exists })
        assertTheFormIsRefused(in: app)

        app.buttons["community-send-dismiss"].tap()
        let description = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", notes, notes))
            .firstMatch
        XCTAssertTrue(
            scrollIntoView(description, in: app),
            "closing a refused form should leave the hike's notes as they were"
        )
    }

    /// The refusal is up, and nothing of the form it replaces is.
    @MainActor
    private func assertTheFormIsRefused(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            element("community-share-refusal", in: app).waitForExistence(timeout: UITestTimeout.existence),
            "the form should say why this hike cannot be shared",
            file: file,
            line: line
        )
        for identifier in [
            "community-share-title",
            "community-share-notes",
            "community-share-photo-count",
            "community-share-confirm",
        ] {
            XCTAssertFalse(
                element(identifier, in: app).exists,
                "a refused form should not draw \(identifier)",
                file: file,
                line: line
            )
        }
    }
}
