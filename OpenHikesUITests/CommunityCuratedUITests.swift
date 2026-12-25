//
//  CommunityCuratedUITests.swift
//  OpenHikesUITests
//
//  The lists that hold OpenStreetMap routes: beside hikes people published, and
//  on their own.
//
//  Half of what is checked here is an absence: of a credit, a menu or a
//  subtitle. One that was always there, or never, would pass a test of one kind
//  alone, so each is asserted on a route and on a hike somebody published.
//

import XCTest

nonisolated final class CommunityCuratedUITests: XCTestCase {
    // MARK: - One list, two sources

    /// The published hikes and the OpenStreetMap routes are in the same list,
    /// with the credit ODbL requires for the routes under it. The limit is
    /// spent on the published ones first, so none of them loses its place: see
    /// ``MergedCommunityTransport``.
    @MainActor
    func testTheListHoldsBothKindsAndCreditsOpenStreetMap() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)

        for title in SeededHike.allTitles + SeededCuratedTrail.allTitles {
            let row = communityRow(titled: title, in: app)
            XCTAssertTrue(
                awaitCommunityAnswer(row, in: app),
                "\"\(title)\" should be listed once both halves have answered"
            )
        }
        XCTAssertTrue(
            isOnScreen("community-osm-credit", in: app),
            "a list holding OpenStreetMap routes must credit its contributors"
        )
    }

    @MainActor
    func testAListOfPublishedHikesOwesOpenStreetMapNoCredit() {
        let app = launchCommunity(scenario: .seeded)
        selectCommunityTab(in: app)
        for title in SeededHike.allTitles {
            XCTAssertTrue(
                awaitCommunityAnswer(communityRow(titled: title, in: app), in: app),
                "\"\(title)\" should be listed before what is under the list is asserted about"
            )
        }
        XCTAssertFalse(
            isOnScreen("community-osm-credit", in: app),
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

    // MARK: - What the screen offers, and what it does not

    /// A curated route says where its data came from, with a link, and has
    /// nobody to report or block. OpenStreetMap has no heights on a hiking
    /// relation, so its chart owes a credit of its own. The `+` saves the route
    /// and opens the hike it saved, as the button under the page does.
    ///
    /// The `+` is looked for first, because it shows that the toolbar has
    /// drawn: only then is the menu's absence about the route. It is tapped
    /// last, because it leaves the screen.
    @MainActor
    func testACuratedRouteCreditsItsSourcesAndOffersOnlyToBeAdded() {
        let app = launchCommunity(scenario: .curated)
        selectCommunityTab(in: app)
        openCommunityHike(titled: SeededCuratedTrail.loopTitle, in: app)

        let add = element("community-import-toolbar-button", in: app)
        XCTAssertTrue(
            add.waitForExistence(timeout: UITestTimeout.navigation),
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

        XCTAssertTrue(
            isOnScreen("community-trail-facts", in: app),
            "a fully tagged route should draw the On the Trail section"
        )
        XCTAssertTrue(
            isOnScreen("community-osm-attribution", in: app),
            "the screen a curated route opens must credit OpenStreetMap with a link"
        )
        XCTAssertTrue(
            scrollUntilVisible(element("elevation-chart", in: app), in: app),
            "a curated route should draw the profile its heights were fetched for"
        )
        XCTAssertTrue(
            scrollUntilVisible(element("community-elevation-attribution", in: app), in: app),
            "the heights are not OpenStreetMap's, so the screen has to say whose they are"
        )

        add.tap()
        XCTAssertTrue(
            element("community-share-button", in: app)
                .waitForExistence(timeout: UITestTimeout.existence),
            "the toolbar's + should save the route and open the hike it saved"
        )
    }

    /// A published hike's heights came from the hiker who walked it, so nobody
    /// is credited for them, and that hiker can be reported and blocked.
    @MainActor
    func testAPublishedHikeOwesNoCreditAndOffersReportAndBlock() {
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
