//
//  CommunityCuratedUITests.swift
//  OpenHikesUITests
//
//  The lists that hold OpenStreetMap routes: beside hikes people published, and
//  on their own.
//
//  Several cases assert both directions, or on both kinds of row in one launch,
//  because half of what they check is an absence: a credit, a menu or a
//  subtitle that was always there, or never, would pass a test of one kind
//  alone.
//

import XCTest

nonisolated final class CommunityCuratedUITests: XCTestCase {
    // MARK: - One list, two sources

    /// The published hikes and the OpenStreetMap routes are in the same list.
    /// The limit is spent on the published ones first, so none of them loses
    /// its place: see ``MergedCommunityTransport``.
    @MainActor
    func testTheListHoldsBothKindsAtOnce() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)

        for title in SeededHike.allTitles + SeededCuratedTrail.allTitles {
            let row = communityRow(titled: title, in: app)
            XCTAssertTrue(
                awaitCommunityAnswer(row, in: app),
                "\"\(title)\" should be listed once both halves have answered"
            )
        }
    }

    /// The credit ODbL requires is under the list only when a curated row is in
    /// it. Two launches, because no gesture changes which database a launch
    /// got.
    @MainActor
    func testTheListCreditsOpenStreetMapOnlyWhenItIsShowingIt() {
        let curated = launchCommunity(scenario: .curated)
        selectCommunityTab(in: curated)
        XCTAssertTrue(
            awaitCommunityAnswer(
                communityRow(titled: SeededCuratedTrail.loopTitle, in: curated),
                in: curated
            ),
            "the curated half should have answered before its footer is asserted about"
        )
        XCTAssertTrue(
            isOnScreen("community-osm-credit", in: curated),
            "a list holding OpenStreetMap routes must credit its contributors"
        )

        let published = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: published)
        XCTAssertTrue(
            awaitCommunityAnswer(
                communityRow(titled: SeededHike.ridgeTitle, in: published),
                in: published
            ),
            "the seeded list should answer before its footer is asserted about"
        )
        XCTAssertFalse(
            isOnScreen("community-osm-credit", in: published),
            "a list of hikes people published owes OpenStreetMap no credit"
        )
    }

    /// With nothing published nearby, the routes still get the heading that
    /// says where the rows are from above them and the credit below them.
    @MainActor
    func testAListOfRoutesAloneHasItsHeadingAndItsCredit() {
        let app = launchCommunity(scenario: .curatedAlone)
        selectCommunityTab(in: app)
        let loop = communityRow(titled: SeededCuratedTrail.loopTitle, in: app)
        let path = communityRow(titled: SeededCuratedTrail.pathTitle, in: app)
        XCTAssertTrue(awaitCommunityAnswer(path, in: app), "the routes should be listed")

        let credit = element("community-osm-credit", in: app)
        XCTAssertTrue(
            scrollUntilVisible(credit, in: app),
            "a list made of nothing but OpenStreetMap routes must credit its contributors"
        )
        XCTAssertGreaterThanOrEqual(
            credit.frame.minY, path.frame.maxY, "the credit stands under the routes it is about"
        )

        // No place name: a UI launch asks no geocoder.
        let heading = app.staticTexts["Community Hikes"]
        XCTAssertTrue(scrollUntilVisible(heading, in: app), "the list should say where its rows are from")
        XCTAssertLessThanOrEqual(heading.frame.maxY, loop.frame.minY, "the heading comes before the rows")
        XCTAssertFalse(
            communityRow(titled: SeededHike.ridgeTitle, in: app).exists,
            "precondition: nothing published is in this list"
        )
    }

    /// A search that fails over routes alone says so once, above the rows it
    /// kept, and offers the retry.
    @MainActor
    func testAFailedSearchOverRoutesAloneSaysSo() {
        let app = launchCommunity(scenario: .curatedThenUnreachable)
        selectCommunityTab(in: app)
        let loop = communityRow(titled: SeededCuratedTrail.loopTitle, in: app)
        XCTAssertTrue(awaitCommunityAnswer(loop, in: app), "the first search should answer")

        // Asked again until it has failed: a tap that lands while the first
        // search is still on its way is refused.
        let pill = element("community-search-this-area", in: app)
        let failure = element("community-refresh-failure", in: app)
        XCTAssertTrue(
            waitUntil(timeout: UITestTimeout.trace) {
                if failure.exists { return true }
                if pill.exists, pill.isEnabled { pill.tap() }
                return failure.exists
            },
            "a search that failed over kept rows has to say so"
        )
        XCTAssertTrue(scrollUntilVisible(failure, in: app))
        XCTAssertTrue(loop.exists, "the routes from the last search that worked are kept")
        XCTAssertLessThanOrEqual(failure.frame.maxY, loop.frame.minY, "the failure comes before the rows")
        XCTAssertTrue(app.buttons["Try Again"].exists, "and it offers the retry")
        XCTAssertFalse(
            element("community-nearby-empty", in: app).exists,
            "the failure is said once, and not in the empty list's words as well"
        )
    }

    // MARK: - What the row says

    /// A curated row spends its subtitle on its shape and its waymark, and a
    /// published one on who walked it.
    @MainActor
    func testACuratedRowSaysWhatTheSignpostSays() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)

        let loop = communityRow(titled: SeededCuratedTrail.loopTitle, in: app)
        XCTAssertTrue(
            awaitCommunityAnswer(loop, in: app),
            "\"\(SeededCuratedTrail.loopTitle)\" should be listed"
        )
        let label = loop.label
        XCTAssertTrue(
            label.contains(SeededCuratedTrail.loopShape),
            "a curated row should say whether the walk ends back at the car: \(label)"
        )
        XCTAssertTrue(
            label.contains(SeededCuratedTrail.loopWaymark),
            "a curated row should say what to follow on the ground: \(label)"
        )
        XCTAssertFalse(
            label.contains("by "),
            "nobody published this route, so there is nobody to credit: \(label)"
        )

        let published = communityRow(titled: SeededHike.ridgeTitle, in: app)
        XCTAssertTrue(
            awaitCommunityAnswer(published, in: app),
            "\"\(SeededHike.ridgeTitle)\" should be listed beside it"
        )
        XCTAssertTrue(
            published.label.contains("by "),
            "a published hike still credits the hiker who shared it: \(published.label)"
        )
    }

    // MARK: - The profile OpenStreetMap cannot supply

    /// A curated route draws an elevation chart, and credits whoever the
    /// heights came from: OpenStreetMap has none on a hiking relation. The
    /// credit is owed by the chart, so the two are asserted together.
    @MainActor
    func testACuratedRouteDrawsAProfileAndSaysWhereItCameFrom() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededCuratedTrail.loopTitle, in: app)

        let chart = element("elevation-chart", in: app)
        XCTAssertTrue(
            scrollUntilVisible(chart, in: app),
            "a curated route should draw the profile its heights were fetched for"
        )
        let credit = element("community-elevation-attribution", in: app)
        XCTAssertTrue(
            scrollUntilVisible(credit, in: app),
            "the heights are not OpenStreetMap's, so the screen has to say whose they are"
        )
    }

    /// Those heights came from the hiker who walked it.
    @MainActor
    func testAPublishedHikeCreditsNobodyForItsHeights() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)

        XCTAssertTrue(
            scrollUntilVisible(element("elevation-chart", in: app), in: app),
            "precondition: the published hike draws a chart of its own"
        )
        XCTAssertFalse(
            element("community-elevation-attribution", in: app).exists,
            "nobody was asked for these heights, so nobody is credited for them"
        )
    }

    // MARK: - What the screen offers, and what it does not

    /// A curated route says where the data came from, with a link, and has
    /// nobody to report or block.
    ///
    /// The `+` is asserted first, because it shows that the toolbar has drawn:
    /// only then is the menu's absence about the route.
    @MainActor
    func testACuratedRouteHasNobodyToReportOrBlock() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededCuratedTrail.loopTitle, in: app)

        XCTAssertTrue(
            isOnScreen("community-trail-facts", in: app),
            "a fully tagged route should draw the On the Trail section"
        )
        XCTAssertTrue(
            isOnScreen("community-osm-attribution", in: app),
            "the screen a curated route opens must credit OpenStreetMap with a link"
        )

        XCTAssertTrue(
            element("community-import-toolbar-button", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation),
            "saving a curated route should be offered as the toolbar's + button"
        )
        XCTAssertFalse(
            element("community-actions-menu", in: app).exists,
            "with nothing to report or block, there is no menu for the import to sit in"
        )
        XCTAssertFalse(
            element("community-report-button", in: app).exists,
            "there is no record for a reviewer to delete, so Report is not offered"
        )
        XCTAssertFalse(
            element("community-block-button", in: app).exists,
            "there is no author, so Block is not offered about nobody"
        )
    }

    /// Tapping the `+` saves the route and opens the hike it saved, as the
    /// button under the page does.
    @MainActor
    func testACuratedRouteIsAddedFromTheToolbarButton() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededCuratedTrail.loopTitle, in: app)

        tapWhenReady(element("community-import-toolbar-button", in: app))

        XCTAssertTrue(
            element("community-share-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the toolbar's + should save the route and open the hike it saved"
        )
    }

    /// A published hike keeps the menu, with both.
    @MainActor
    func testAPublishedHikeStillOffersReportAndBlock() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededHike.ridgeTitle, in: app)

        openActionsMenu(in: app)
        XCTAssertTrue(
            element("community-report-button", in: app)
                .waitForExistence(timeout: UITestTimeout.navigation),
            "a hike somebody published can be reported"
        )
        XCTAssertTrue(
            element("community-block-button", in: app).exists,
            "a hike somebody published has an author to block"
        )
    }
}

// MARK: - Gestures these cases share

private extension CommunityCuratedUITests {
    /// Opens the preview's *Add, report or block* menu.
    @MainActor
    func openActionsMenu(in app: XCUIApplication) {
        let menu = element("community-actions-menu", in: app)
        XCTAssertTrue(
            menu.waitForExistence(timeout: UITestTimeout.existence),
            "the actions menu should be offered on a hike somebody published"
        )
        menu.tap()
    }

    /// Whether `identifier` is anywhere on the screen, scrolling to look.
    ///
    /// `exists` and not ``XCTestCase/isReachable(_:in:)``: what this is asked
    /// about are section containers, and the question is whether the section is
    /// on the page at all.
    @MainActor
    func isOnScreen(_ identifier: String, in app: XCUIApplication) -> Bool {
        let target = element(identifier, in: app)
        if target.waitForExistence(timeout: UITestTimeout.navigation) { return true }
        scrollUntilVisible(target, in: app)
        return target.exists
    }
}
