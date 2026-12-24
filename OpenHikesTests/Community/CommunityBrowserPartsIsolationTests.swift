//
//  CommunityBrowserPartsIsolationTests.swift
//  OpenHikesTests
//
//  What the browser holds in three objects, the nearby list, the typed name's
//  rows and the open preview, is drawn by different views. A change in one
//  wakes nothing that reads the others.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Community browser parts isolation", .timeLimit(.minutes(1)))
struct CommunityBrowserPartsIsolationTests {
    private static let route = [
        RouteCoordinate(latitude: 47.63, longitude: 12.86),
        RouteCoordinate(latitude: 47.64, longitude: 12.87),
    ]

    /// One counter for each part, reading what its views read.
    @MainActor
    private struct Readers {
        let nearby: ObservationCounter
        let matches: ObservationCounter
        let lines: ObservationCounter
        let pins: ObservationCounter

        init(_ browser: CommunityBrowser) {
            nearby = ObservationCounter {
                _ = browser.nearbyListings
                _ = browser.state
            }
            matches = ObservationCounter { _ = browser.titleSearch.matchingListings }
            lines = ObservationCounter { _ = browser.routeLines }
            pins = ObservationCounter {
                _ = browser.preview.photoPins
                _ = browser.preview.photoPinSelection
                _ = browser.preview.highlight
            }
        }
    }

    private let transport = StubCommunityTransport()

    /// A browser whose list has landed, with nothing typed and no preview open.
    private func browsing() async -> CommunityBrowser {
        transport.listingsResult = .success([.stub(id: "nearby")])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        return browser
    }

    @Test("a typed name's answer wakes its own rows alone")
    func aTypedNameWakesItsRowsAlone() async {
        let browser = await browsing()
        let readers = Readers(browser)

        transport.listingsResult = .success([.stub(id: "typed")])
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)
        await settleDelegateHop(until: "the rows to be drawn") { readers.matches.count > 0 }
        await readers.matches.settle()

        #expect(readers.matches.count == 1)
        #expect(readers.nearby.count == 0)
        #expect(readers.lines.count == 0)
        #expect(readers.pins.count == 0)
    }

    @Test("a preview's route wakes the map's lines and neither list")
    func aPreviewWakesNeitherList() async {
        let browser = await browsing()
        let readers = Readers(browser)
        let listing = CommunityListing.stub(id: "nearby")

        browser.preview.opened(listing)
        browser.preview.loaded(Self.route, of: listing)
        await settleDelegateHop(until: "the line to be drawn") { readers.lines.count > 0 }
        browser.preview.closed(listing)
        await settleDelegateHop(until: "the line to be taken down") { readers.lines.count > 1 }
        await readers.lines.settle()

        #expect(readers.lines.count == 2)
        #expect(readers.nearby.count == 0)
        #expect(readers.matches.count == 0)
    }

    @Test("a nearby answer wakes neither the typed name's rows nor the preview's pins")
    func aNearbyAnswerWakesNeitherOther() async {
        let browser = await browsing()
        let readers = Readers(browser)

        transport.listingsResult = .success([.stub(id: "elsewhere")])
        browser.searchVisibleArea()
        await settleRequests(of: browser)
        await settleDelegateHop(until: "the list to be drawn") { readers.nearby.count > 0 }
        await readers.nearby.settle()

        #expect(browser.nearbyListings.map(\.id) == ["elsewhere"])
        #expect(readers.matches.count == 0)
        #expect(readers.pins.count == 0)
    }
}
