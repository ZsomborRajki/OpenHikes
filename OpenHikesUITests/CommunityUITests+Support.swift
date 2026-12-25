//
//  CommunityUITests+Support.swift
//  OpenHikesUITests
//
//  The seeded public database as this bundle knows it, and the steps every
//  community scenario starts with.
//
//  The constants are copies of ``SeededCommunityTransport``'s and its curated
//  and Commons sources', spelled the same way: this bundle runs out of process
//  and cannot import the app.
//

import CoreLocation
import XCTest

/// What `--ui-test-community=seeded` puts in the public database.
nonisolated enum SeededHike {
    /// Anna's two, and Bern's one, so that blocking Anna leaves a row behind:
    /// an emptied list would look like a failure.
    static let ridgeTitle = "Thumsee Ridge Traverse"
    static let lakeTitle = "Lakeside Circuit"
    static let lakeAuthor = "Bern"
    static let scrambleTitle = "Ostwand Scramble"

    static let allTitles = [ridgeTitle, lakeTitle, scrambleTitle]

    /// Only the ridge carries photographs, for an import with them and one
    /// without.
    static let ridgePhotoCount = 2
}

/// What `--ui-test-community=curated` adds beside the published hikes.
///
/// A pair, because what is worth asserting is how the two rows differ: one
/// carries every fact a route can, and the other almost none.
nonisolated enum SeededCuratedTrail {
    /// Fully tagged: `roundtrip=yes`, an `osmc:symbol`, both ends, a via, an
    /// operator and a website.
    static let loopTitle = "Lattenberg Rundweg"
    /// Nothing but a name and a network, so its shape is derived from the
    /// line's two ends and it has no waymark at all.
    static let pathTitle = "Schwarzbach Steig"

    static let allTitles = [loopTitle, pathTitle]

    /// The two parts ``CommunityHikeRow`` spends a curated row's subtitle on,
    /// as the loop's tags spell them. The row's glyph is hidden from
    /// accessibility, so these are what a test can read.
    static let loopShape = "Loop"
    static let loopWaymark = "Red waymark 7"
}

/// What `--ui-test-community=seeded` puts on a trail that somebody else
/// published. Cass is a third person, so that blocking the contributor and
/// blocking the trail's author can be told apart.
nonisolated enum SeededContribution {
    static let author = "Cass"
    /// On a hike whose own author published none, so a strip there is the
    /// contributed photographs and nothing else.
    static let photoCount = 3
}

/// Which stand-in database a scenario asks for. Mirrors
/// ``SeededCommunityTransport/Scenario``.
nonisolated enum SeededCommunityScenario: String {
    /// ``curated``, plus photographs from Wikimedia Commons along its two
    /// routes. Kept out of ``curated`` so that a contributed photograph there
    /// cannot be mistaken for one of these.
    case commons = "commons"
    /// ``seeded``, plus the two OpenStreetMap routes: the mixed list the
    /// shipping app draws.
    case curated = "curated"
    /// The two OpenStreetMap routes with nothing published beside them.
    case curatedAlone = "curatedAlone"
    /// ``curatedAlone`` for one search, and no signal for every one after it.
    case curatedThenUnreachable = "curatedThenUnreachable"
    /// ``seeded``, with a reviewer who has said no, so a shared hike turns out
    /// to be gone.
    case declined = "declined"
    case empty = "empty"
    case failing = "failing"
    /// ``seeded``, with a reviewer who has said yes, so a shared hike turns out
    /// published.
    case published = "published"
    /// ``seeded``, with a queue in front of it. Every scenario but this and the
    /// next refuses the queue, as the server refuses anybody who is not a
    /// reviewer.
    case reviewing = "reviewing"
    /// ``reviewing``, whose first photo takedown unlists the photographs and
    /// cannot delete the submission behind them.
    case reviewingCutShort = "reviewingCutShort"
    case seeded = "seeded"
    /// Two walks and two waymarked routes around the Königssee, for the App
    /// Store frame of the nearby list alone.
    case showcase = "showcase"
    /// ``published``, and then not: one yes from
    /// `publishedRecord(of:submissionID:)` and `nil` after it, for a hike
    /// believed live and then found gone.
    case takenDown = "takenDown"
}

/// What `--ui-test-community=reviewing` puts in the reviewer's queue.
///
/// Shares no word with ``SeededHike``'s titles, so a match in one list cannot
/// pass for one in the other.
nonisolated enum SeededQueuedHike {
    static let title = "Karwendel Hut Approach"
    static let photographedTitle = "Steinerne Rinne"
    static let allTitles = [title, photographedTitle]
    /// How many photographs ``photographedTitle`` arrives with, once its
    /// preview has downloaded them.
    static let photoCount = 2
}

/// What `--ui-test-community=commons` adds: three Wikimedia Commons photographs
/// on every route, and three just south of the middle of the area the tab
/// searches. The east one of those has two more beside it, which the map draws
/// as one group.
nonisolated enum SeededCommons {
    static let firstAuthor = "Anna Berger"
    static let license = "CC BY-SA 4.0"
    static let count = 3
    /// The east photograph and the two taken beside it.
    static let groupCount = 3
}

/// How many screens ``XCTestCase/awaitCommunityAnswer(_:in:)`` walks before
/// turning round: enough to reach the end of anything these scenarios seed, on
/// a sheet that shows four rows.
private let communityListSweepScreens = 4

extension XCTestCase {
    /// A launch with a stand-in public database, the map starting over the
    /// fixture trailhead, and the sheet already open.
    ///
    /// ``CommunityBrowser`` asks about a region, so the map is started where
    /// the seeded hikes are, by `--ui-test-map-start`. The simulated fix alone
    /// would not do: it arrives only with the location permission, which is
    /// whatever the last scenario on this simulator left behind. The fix is set
    /// at the same spot for the hiker's own dot.
    @MainActor
    @discardableResult func launchCommunity(
        scenario: SeededCommunityScenario,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = makeApp(
            arguments: [
                "--ui-test-expanded-sheet",
                "--ui-test-enable-location",
                "--ui-test-community=\(scenario.rawValue)",
                "--ui-test-map-start=\(UITestFixture.trailheadLatitude),\(UITestFixture.trailheadLongitude)",
            ] + extraArguments
        )
        // No `resetAuthorizationStatus(for: .location)`: nothing here needs the
        // permission, and the reset has hung for thirty seconds on a loaded
        // runner. The recording suites keep it (`launchWithLocation`), because
        // the prompt it brings back is what grants them a precise location.
        addLocationPermissionMonitor()
        setSimulatedLocation(UITestFixture.trailheadCoordinate)
        addTeardownBlock { @MainActor in XCUIDevice.shared.location = nil }
        return launch(app)
    }

    /// Selects the Community half of the sheet's picker, which is also what
    /// starts the browsing: see `MapSheetCommunitySection.swift`.
    ///
    /// The segment is matched on the app, not through the picker's identifier,
    /// which sits on a container that is not reliably in the tree once a pushed
    /// screen has been popped off the sheet.
    @MainActor
    func selectCommunityTab(in app: XCUIApplication) {
        let community = app.buttons["Community"]
        // The launch-scale wait: this is the first thing a community scenario
        // asks for.
        XCTAssertTrue(
            community.waitForExistence(timeout: UITestTimeout.trace),
            "a launch with a community transport should offer the Community segment"
        )
        // Until it is selected, not once: see ``tapUntilSelected(_:timeout:)``.
        XCTAssertTrue(tapUntilSelected(community), "tapping Community should select it")
        searchThisAreaIfOffered(in: app)
    }

    /// Taps *Search this area* if the browser offers it, and waits for the
    /// browser to have answered.
    ///
    /// A map that has moved is a new question, and nothing is asked until the
    /// hiker taps: see ``CommunityQueryPolicy``. Three things end the wait: the
    /// pill, which is tapped; a row; or the state row of an area with nothing
    /// in it.
    @MainActor
    func searchThisAreaIfOffered(in app: XCUIApplication) {
        let pill = element("community-search-this-area", in: app)
        let state = element("community-nearby-empty", in: app)
        let anyRow = app.descendants(matching: .any)
            .matching(identifier: "community-hike-row")
            .firstMatch
        // The state row is also what an unsearched browser draws, so it ends
        // the wait only once the pill has had its time to appear.
        let grace = Date().addingTimeInterval(UITestTimeout.navigation)

        let answered = waitUntil(timeout: UITestTimeout.trace) {
            if pill.exists {
                pill.tap()
                return true
            }
            if anyRow.exists { return true }
            return state.exists && Date() > grace
        }
        XCTAssertTrue(
            answered,
            "the community list never answered: no Search this area, no row and no empty state"
        )
    }

    /// Waits for `target` in the community list, tapping *Search this area*
    /// again whenever it comes back: the map can settle twice after a launch.
    ///
    /// Each pass also moves the list by one screen, because `List` builds its
    /// rows lazily and a row past the fold is not in the tree. It goes down and
    /// then back up, and never up by more than it went down: a swipe down with
    /// the list at its top moves the sheet.
    @MainActor
    @discardableResult func awaitCommunityAnswer(
        _ target: XCUIElement,
        in app: XCUIApplication
    ) -> Bool {
        let pill = element("community-search-this-area", in: app)
        let container = scrollContainer(in: app)
        // How far this sweep has walked the list down, so it can walk back.
        var walked = 0
        return waitUntil(timeout: UITestTimeout.trace) {
            // In reach and not merely there, because the callers read this
            // row's label or tap it.
            if isReachable(target, in: app) { return true }
            if pill.exists { pill.tap() }
            if walked < communityListSweepScreens {
                container.swipeUp()
                walked += 1
            } else if walked > 0 {
                container.swipeDown()
                walked -= 1
            }
            return isReachable(target, in: app)
        }
    }

    /// The other half of the picker: the hiker's own hikes.
    @MainActor
    func selectMyHikesTab(in app: XCUIApplication) {
        let mine = app.buttons["My Hikes"]
        XCTAssertTrue(
            mine.waitForExistence(timeout: UITestTimeout.existence),
            "the picker should still offer the hiker's own list"
        )
        mine.tap()
    }

    /// A published hike's row.
    ///
    /// ``CommunityHikeRow`` is one combined element, like the hiker's own rows,
    /// so the title is matched against its label.
    @MainActor
    func communityRow(
        titled title: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "community-hike-row")
            .matching(NSPredicate(format: "label CONTAINS %@", title))
            .firstMatch
    }

    /// The preview's Photos heading.
    ///
    /// Drawn only when there are photographs under it, so its presence says
    /// they were downloaded. On a curated route it is also up, with a spinner,
    /// while Wikimedia Commons is being asked, so a test about that route's
    /// pictures waits on a picture as well.
    @MainActor
    func communityPhotoStrip(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts["Photos"]
    }

    /// One picture in the preview's strip, by its place in the submission.
    ///
    /// It opens ``CommunityPhotoViewer`` at that picture.
    @MainActor
    func communityPhotoTile(at index: Int, in app: XCUIApplication) -> XCUIElement {
        element("community-photo-\(index)", in: app)
    }

    /// The *Community* tab's map pin for the first Commons photograph of the
    /// area search — the west one of the three.
    ///
    /// Named, and not the first pin to match: the middle photograph stands
    /// where the seeded ``SeededHike/scrambleTitle`` starts, and a tap there
    /// can land on the hike's pin.
    @MainActor
    func communityCommonsPhotoPin(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "community-commons-photo-pin")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Photo by \(SeededCommons.firstAuthor)"))
            .firstMatch
    }

    /// The *Community* tab's map pin for the group of Commons photographs the
    /// area search stands beside its east one — see ``SeededCommons``.
    @MainActor
    func communityCommonsPhotoGroup(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "community-commons-photo-group")
            .firstMatch
    }

    /// Opens a published hike and waits for its preview to have finished
    /// loading.
    ///
    /// The tapped row leaving the tree comes first, because it is the push
    /// finishing. The loading row is drawn only by the pushed screen, so asked
    /// any earlier, "is it still loading?" is answered by the list, which never
    /// is.
    @MainActor
    func openCommunityHike(titled title: String, in app: XCUIApplication) {
        let row = communityRow(titled: title, in: app)
        XCTAssertTrue(
            awaitCommunityAnswer(row, in: app),
            "\"\(title)\" should be listed before it can be opened"
        )
        row.tap()
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.navigation) { !row.exists },
            "tapping \"\(title)\" should push its preview over the list"
        )
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) {
                !element("community-hike-loading", in: app).exists
            },
            "the preview for \"\(title)\" never finished loading"
        )
    }

    /// Imports the bundled GPX, shares it, and leaves the hike's own screen on
    /// top with a submission against it. Sharing is the only thing in the app
    /// that writes ``Hike/communitySubmissionID``.
    @MainActor
    func shareTheImportedHike(
        scenario: SeededCommunityScenario,
        extraArguments: [String] = [],
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIApplication {
        let app = launchCommunity(
            scenario: scenario,
            extraArguments: ["--ui-test-import-gpx=\(UITestFixture.gpxName)"] + extraArguments
        )
        openHikeDetail(in: app)

        tapWhenReady(element("community-share-button", in: app), file: file, line: line)
        element("community-author-field", in: app).tap()
        element("community-author-field", in: app).typeText("Ada")
        tapWhenReady(element("community-share-confirm", in: app), file: file, line: line)
        XCTAssertTrue(
            element("community-share-sent", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "a submitted hike should say it is waiting for review",
            file: file,
            line: line
        )
        app.buttons["community-send-dismiss"].tap()
        return app
    }

    /// Blocks the author of a listed hike from its preview, and waits for the
    /// list to be back without it. `remaining` is a hike by somebody else.
    ///
    /// `remaining` is what makes the blocked hike's absence mean anything:
    /// while the preview is up the list is not in the tree at all, so the
    /// absence alone passes before the block has landed.
    @MainActor
    func blockAuthor(
        ofHikeTitled title: String,
        leaving remaining: String,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        openCommunityHike(titled: title, in: app)
        tapWhenReady(element("community-actions-menu", in: app), file: file, line: line)
        tapWhenReady(element("community-block-button", in: app), file: file, line: line)
        tapWhenReady(element("community-block-confirm", in: app), file: file, line: line)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.existence) {
                communityRow(titled: remaining, in: app).exists
                    && !communityRow(titled: title, in: app).exists
            },
            "blocking its author should take \"\(title)\" off the list and leave \"\(remaining)\"",
            file: file,
            line: line
        )
    }
}
