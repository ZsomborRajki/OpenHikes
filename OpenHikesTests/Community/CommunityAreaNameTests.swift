//
//  CommunityAreaNameTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Testing

/// What the shared-hikes section is headed with, and when.
///
/// The header used to say *Nearby*, which named the query and never the
/// answer. A hiker who had panned, or who opened the app somewhere they were
/// not yesterday, had no way to tell which "here" the rows were from — and a
/// name that lagged behind the list would be worse than none, because it would
/// be a place the rows are not about.
@MainActor
@Suite("Community area name")
struct CommunityAreaNameTests {
    /// Waits for every request to finish and, when `names` is given, for the
    /// geocode beside them to have been asked `count` times in all. The name
    /// is asked for beside the request rather than inside it, so the
    /// browser's being idle says nothing about it; the stub's count does, and
    /// the browser publishes the name in the same main-actor turn the stub
    /// answers in.
    private func settle(
        _ browser: CommunityBrowser,
        naming names: StubAreaNames? = nil,
        times count: Int = 1,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await settleRequests(of: browser, sourceLocation: sourceLocation)
        guard let names else { return }
        await settleDelegateHop(
            until: "the area name to have been asked for \(count) times",
            sourceLocation: sourceLocation
        ) { names.asked.count >= count }
    }

    @Test("the searched area is named once something has answered")
    func committingNamesTheArea() async {
        let names = StubAreaNames(answer: "Esztergom")
        let browser = CommunityBrowser(
            transport: StubCommunityTransport(),
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)

        #expect(browser.areaName == "Esztergom")
        #expect(names.asked.count == 1)
        #expect(names.asked.first?.latitude == 47.63)
    }

    /// The name has to describe the rows. A geocode that has not come back is
    /// no name at all rather than the previous area's — but *which* rows is
    /// the part this gets right and an earlier version did not.
    ///
    /// The old name is dropped when the new results **land**, not when the
    /// request starts. Dropping it at the start looks equivalent and is not:
    /// the rows on screen are still the old area's until a reply replaces
    /// them, and a request that fails never replaces them at all. See
    /// `failedSearchKeepsTheAnsweredAreaName`, which is the case that
    /// distinguishes the two.
    @Test("searching somewhere else drops the old name when the new rows land")
    func aNewAreaDropsTheOldName() async {
        let names = StubAreaNames(answer: "Esztergom")
        let browser = CommunityBrowser(
            transport: StubCommunityTransport(),
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)
        #expect(browser.areaName == "Esztergom")

        names.answer = nil
        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        #expect(
            browser.areaName == "Esztergom",
            "in flight, the header still describes the rows that are still up"
        )
        await settle(browser, naming: names, times: 2)

        #expect(browser.areaName == nil)
        #expect(names.asked.count == 2)
        #expect(names.asked.last?.latitude == 48.03)
    }

    /// A pan the hiker never confirms changes nothing the header says,
    /// because it changes nothing the list shows.
    @Test("a pan does not rename the list")
    func aPanDoesNotRename() async {
        let names = StubAreaNames(answer: "Esztergom")
        let browser = CommunityBrowser(
            transport: StubCommunityTransport(),
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)

        browser.regionDidSettle(communityRegion(latitude: 48.03))
        await settle(browser)

        #expect(browser.areaName == "Esztergom")
        #expect(names.asked.count == 1)
    }

    /// The heading stays with the rows it heads.
    ///
    /// This used to assert that hiding the section forgot the name, so that
    /// asking for it again did not open on a place from another session. There
    /// is no other session to open on any more: ``CommunityBrowser`` keeps the
    /// rows and the ``CommunitySearchArea`` they answer about across the tab,
    /// and a name is only ever published over rows it describes — see
    /// ``CommunityBrowser/nameArea(_:)``, which will not publish one for an
    /// area that is not ``CommunityBrowser``'s `resultsArea`. Forgetting the
    /// name alone would have brought the list back under *Nearby* with
    /// Esztergom's hikes in it, which is the one thing the heading exists to
    /// prevent.
    @Test("the heading comes back with the rows it describes")
    func theNameSurvivesTheTab() async {
        let names = StubAreaNames(answer: "Esztergom")
        let browser = CommunityBrowser(
            transport: StubCommunityTransport(),
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)

        browser.stopBrowsing()
        browser.startBrowsing()
        await settle(browser)

        #expect(browser.areaName == "Esztergom")
        #expect(names.asked.count == 1, "coming back re-geocodes nothing")
    }

    @Test("leaving the tab before the name lands does not lose it", arguments: [false, true])
    func leavingBeforeTheNameLandsKeepsIt(returnsFirst: Bool) async {
        let gate = AsyncGate()
        let names = StubAreaNames(answer: "Esztergom")
        names.beforeNameReturns = { await gate.wait() }
        let browser = CommunityBrowser(
            transport: StubCommunityTransport(),
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)
        #expect(browser.areaName == nil, "precondition: the rows landed before their name")

        browser.stopBrowsing()
        if returnsFirst { browser.startBrowsing() }
        await gate.open()
        await settleDelegateHop(until: "the name to land") { browser.areaName != nil }
        browser.startBrowsing()

        #expect(browser.areaName == "Esztergom")
        #expect(names.asked.count == 1, "the return asks for nothing")
    }

    @Test("a name that cannot be had again leaves the same rows their heading")
    func aFailedNameKeepsTheHeadingOfTheSameArea() async {
        let names = StubAreaNames(answer: "Esztergom")
        let browser = CommunityBrowser(
            transport: StubCommunityTransport(),
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)

        names.answer = nil
        browser.searchVisibleArea()
        browser.stopBrowsing()
        await settle(browser, naming: names, times: 2)
        browser.startBrowsing()

        #expect(browser.areaName == "Esztergom")
    }

    /// The refill asks for no name, so the heading has only the one it wears.
    ///
    /// - Parameter searchingElsewhere: Whether the hiker left with a search of
    ///   another area out, whose name was the last asked for.
    @Test("a refill after a block keeps the heading over a tab switch", arguments: [false, true])
    func aRefillKeepsTheName(searchingElsewhere: Bool) async {
        let transport = StubCommunityTransport()
        let names = StubAreaNames(answer: "Area A")
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = CommunityBrowser(transport: transport, blockList: blocks, areaNames: names)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)

        if searchingElsewhere {
            names.answer = "Area B"
            browser.regionDidSettle(communityRegion(latitude: 48.03))
            browser.searchVisibleArea()
        }
        browser.stopBrowsing()
        await settle(browser, naming: names, times: searchingElsewhere ? 2 : 1)
        browser.startBrowsing()
        #expect(browser.nearbyListings.map(\.id) == ["theirs"], "precondition: area A's rows are kept")
        #expect(browser.areaName == "Area A")

        transport.listingsResult = .success([.stub(id: "somebody-else", authorID: "author-2")])
        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await settle(browser)

        #expect(browser.nearbyListings.map(\.id) == ["somebody-else"])
        #expect(browser.areaName == "Area A")
    }

    /// A launch that must not reach CloudKit must not reach MapKit's geocoder
    /// either — see ``OpenHikesModel/makeCommunityBrowser(transport:blocks:maker:)``.
    @Test("a browser with no namer heads its list with nothing")
    func anAbsentNamerIsInert() async {
        let browser = CommunityBrowser(
            transport: StubCommunityTransport(),
            blockList: .scratch()
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser)

        #expect(browser.areaName == nil)
    }

    // MARK: A name may only ever describe the rows that arrived

    /// The header used to be renamed by the geocode alone, whatever became of
    /// the request beside it. Load area A, pan to B, accept *Search this
    /// area*: MapKit names B, the CloudKit request fails, the rows are
    /// deliberately kept — and the section sat there showing A's hikes under
    /// "Community Hikes · near Area B".
    @Test("a failed search leaves the header describing the rows still on screen")
    func failedSearchKeepsTheAnsweredAreaName() async {
        let transport = StubCommunityTransport()
        let names = StubAreaNames(answer: "Area A")
        transport.listingsResult = .success([.stub(id: "area-a")])
        let browser = CommunityBrowser(
            transport: transport,
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)
        #expect(browser.areaName == "Area A", "precondition")

        names.answer = "Area B"
        transport.listingsResult = .failure(.unreachable)
        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        await settle(browser, naming: names, times: 2)

        #expect(browser.state == .failed(.unreachable))
        #expect(
            browser.nearbyListings.map(\.id) == ["area-a"],
            "the rows that were true when they arrived are kept"
        )
        #expect(
            browser.areaName == "Area A",
            "and the header goes on describing them, not the area that failed"
        )
    }

    /// The other direction, and the reason the name is not simply left alone:
    /// results that land before their geocode must not inherit the previous
    /// area's name either. Nothing is better than wrong until MapKit answers.
    @Test("results that arrive before their name are headed with no name")
    func resultsWithoutANameYetDropTheOldOne() async {
        let transport = StubCommunityTransport()
        let names = StubAreaNames(answer: "Area A")
        transport.listingsResult = .success([.stub(id: "area-a")])
        let browser = CommunityBrowser(
            transport: transport,
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)
        #expect(browser.areaName == "Area A", "precondition")

        names.answer = nil
        transport.listingsResult = .success([.stub(id: "area-b")])
        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        await settle(browser, naming: names, times: 2)

        #expect(browser.nearbyListings.map(\.id) == ["area-b"])
        #expect(browser.areaName == nil, "a name that cannot be resolved is no name")
    }

    /// A successful search does still rename the header — the fix above must
    /// not have made the name sticky.
    @Test("a successful search renames the header")
    func successfulSearchRenamesTheHeader() async {
        let transport = StubCommunityTransport()
        let names = StubAreaNames(answer: "Area A")
        transport.listingsResult = .success([.stub(id: "area-a")])
        let browser = CommunityBrowser(
            transport: transport,
            blockList: .scratch(),
            areaNames: names
        )
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settle(browser, naming: names)

        names.answer = "Area B"
        transport.listingsResult = .success([.stub(id: "area-b")])
        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        await settle(browser, naming: names, times: 2)

        #expect(browser.nearbyListings.map(\.id) == ["area-b"])
        #expect(browser.areaName == "Area B")
    }
}
