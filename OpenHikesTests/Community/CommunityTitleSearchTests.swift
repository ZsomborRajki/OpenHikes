import Foundation
import MapKit
@testable import OpenHikes
import Testing

@MainActor
@Suite("Community title search debounce", .timeLimit(.minutes(1)))
struct CommunityTitleSearchTests {
    private let transport = StubCommunityTransport()
    private let clock = CommunitySearchClock()
    private let keystrokeInterval: Duration = .milliseconds(100)
    private let quietPeriod: Duration = .milliseconds(300)

    private func edit(_ query: String, in search: CommunityTitleSearch) -> Task<Void, Never> {
        search.prepare(matching: query)
        return Task { await search.searchAfterQuietPeriod(matching: query, clock: clock) }
    }

    private func waitForClock() async {
        await settleDelegateHop(until: "the quiet-period wait is registered") { clock.pendingWaits == 1 }
    }

    @Test("a burst asks once, only after the last edit's quiet period")
    func burst() async {
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        var pending: Task<Void, Never>?
        for query in ["P", "Pi", "Pil", "Pili", "Pilis"] {
            pending?.cancel()
            await pending?.value
            pending = edit(query, in: search)
            await waitForClock()
            clock.advance(by: keystrokeInterval)
            #expect(transport.recording.titleQueries.isEmpty)
        }
        clock.advance(by: quietPeriod - keystrokeInterval)
        await pending?.value
        await settleRequests(of: search)
        #expect(transport.recording.titleQueries == ["Pilis"])
    }

    @Test("clearing immediately drops matches and cancels pending work")
    func clear() async {
        transport.listingsResult = .success([.stub()])
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        search.search(matching: "existing")
        await settleRequests(of: search)
        #expect(!search.matchingListings.isEmpty)
        let pending = edit("Pilis", in: search)
        await waitForClock()
        search.prepare(matching: " \n ")
        #expect(search.matchingListings.isEmpty)
        pending.cancel()
        await pending.value
        await search.searchAfterQuietPeriod(matching: "", clock: clock)
        clock.advance(by: quietPeriod)
        #expect(clock.pendingWaits == 0)
        #expect(transport.recording.titleQueries == ["existing"])
    }

    /// An emptied field leaves nothing of the search behind.
    @Test("clearing the query empties the matches")
    func clearingQueryEmptiesMatches() async {
        transport.listingsResult = .success([.stub()])
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        search.search(matching: "Pilis")
        await settleRequests(of: search)
        #expect(!search.matchingListings.isEmpty)

        search.search(matching: "   ")
        #expect(search.matchingListings.isEmpty)
    }

    @Test("Return flushes once and equivalent edits reuse the answer")
    func submitAndDeduplicate() async {
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        let pending = edit("Pilis", in: search)
        await waitForClock()
        search.search(matching: "Pilis")
        await settleRequests(of: search)
        #expect(transport.recording.titleQueries == ["Pilis"])
        clock.advance(by: quietPeriod)
        await pending.value
        await search.searchAfterQuietPeriod(matching: "  PILIS\n", clock: clock)
        search.search(matching: "pilis")
        await settleRequests(of: search)
        #expect(clock.pendingWaits == 0)
        #expect(transport.recording.titleQueries == ["Pilis"])
    }

    /// The deduplication that makes Return cheap must not also make a failed
    /// search unrepeatable: nothing on screen reports the failure, so pressing
    /// Return again is the whole of the retry a hiker has.
    @Test("a failed title search can be submitted again")
    func retryAfterFailure() async {
        transport.listingsResult = .failure(.unreachable)
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        search.search(matching: "Pilis")
        await settleRequests(of: search)
        #expect(transport.recording.titleQueries == ["Pilis"])
        #expect(search.matchingListings.isEmpty)

        transport.listingsResult = .success([.stub(id: "pilis")])
        search.search(matching: "Pilis")
        await settleRequests(of: search)
        #expect(transport.recording.titleQueries == ["Pilis", "Pilis"])
        #expect(search.matchingListings.map(\.id) == ["pilis"])

        // And the answer that arrived is reused, so the retry has not simply
        // turned the guard off.
        search.search(matching: "  PILIS ")
        await settleRequests(of: search)
        #expect(transport.recording.titleQueries == ["Pilis", "Pilis"])
    }

    /// The one this pair is really about: matches belong to the word that
    /// produced them, so a request that never answered cannot leave the
    /// previous word's hikes standing as if they answered this one.
    @Test("a failed search does not leave the previous word's matches up")
    func aFailedSearchDropsTheOldMatches() async {
        transport.listingsResult = .success([.stub(id: "pilis")])
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        search.search(matching: "Pilis")
        await settleRequests(of: search)
        #expect(search.matchingListings.map(\.id) == ["pilis"])

        transport.listingsResult = .failure(.unreachable)
        search.search(matching: "Alps")
        await settleRequests(of: search)

        #expect(
            search.matchingListings.isEmpty,
            "Pilis Ridge offered as a match for Alps, with nothing saying so"
        )
        #expect(transport.recording.titleQueries == ["Pilis", "Alps"])
    }

    /// And not while the new word is still being asked about either: rows
    /// under a query the hiker has moved on from are wrong before the request
    /// fails, not only after.
    @Test("a search in flight does not show the previous word's matches")
    func aPendingSearchDropsTheOldMatches() async {
        let gate = TitleResponseGate()
        transport.listingsResult = .success([.stub(id: "pilis")])
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        search.search(matching: "Pilis")
        await settleRequests(of: search)
        #expect(search.matchingListings.map(\.id) == ["pilis"])

        transport.beforeListingsReturn = { await gate.waitForFirstRequest() }
        transport.listingsResult = .success([.stub(id: "alps")])
        search.search(matching: "Alps")
        await settleDelegateHop(until: "the new query reaches the transport") {
            transport.recording.titleQueries == ["Pilis", "Alps"]
        }
        #expect(search.matchingListings.isEmpty)

        await gate.open()
        await settleRequests(of: search)
        #expect(search.matchingListings.map(\.id) == ["alps"])
    }

    @Test("a disappearing field cancels its wait without a request")
    func disappearance() async {
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        let pending = edit("Pilis", in: search)
        await waitForClock()
        pending.cancel()
        await pending.value
        clock.advance(by: quietPeriod)
        #expect(clock.pendingWaits == 0)
        #expect(transport.recording.titleQueries.isEmpty)
        let replacement = edit("Pilis", in: search)
        await waitForClock()
        clock.advance(by: quietPeriod)
        await replacement.value
        await settleRequests(of: search)
        #expect(transport.recording.titleQueries == ["Pilis"])
    }

    @Test("nearby requests run while a title is waiting")
    func nearbyIsIndependent() async {
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        let pending = edit("Pilis", in: browser.titleSearch)
        await waitForClock()
        browser.regionDidSettle(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47, longitude: 12),
            latitudinalMeters: 20_000,
            longitudinalMeters: 20_000
        ))
        browser.startBrowsing()
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(transport.recording.titleQueries.isEmpty)
        clock.advance(by: quietPeriod)
        await pending.value
        await settleRequests(of: browser)
        #expect(transport.recording.titleQueries == ["Pilis"])
    }

    @Test("an edit invalidates a response before its quiet period", arguments: ["new", ""])
    func invalidateImmediately(query: String) async {
        let gate = TitleResponseGate()
        transport.beforeListingsReturn = { await gate.waitForFirstRequest() }
        transport.listingsResult = .success([.stub(id: "old")])
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        search.search(matching: "old")
        await settleDelegateHop(until: "the old query reaches the transport") {
            transport.recording.titleQueries == ["old"]
        }
        search.prepare(matching: query)
        await gate.open()
        await settleRequests(of: search)
        #expect(search.matchingListings.isEmpty)
        #expect(transport.recording.titleQueries == ["old"])
    }

    @Test("an old response arriving last cannot replace the newer answer")
    func staleResponse() async {
        let gate = TitleResponseGate()
        transport.beforeListingsReturn = { await gate.waitForFirstRequest() }
        let search = CommunityTitleSearch(transport: transport, blockList: .scratch())
        search.search(matching: "old")
        await settleDelegateHop(until: "the old query reaches the transport") {
            transport.recording.titleQueries == ["old"]
        }
        let pending = edit("new", in: search)
        await waitForClock()
        transport.listingsResult = .success([.stub(id: "new")])
        clock.advance(by: quietPeriod)
        await pending.value
        await settleDelegateHop(until: "the new answer is published") {
            search.matchingListings.map(\.id) == ["new"]
        }
        transport.listingsResult = .success([.stub(id: "old")])
        await gate.open()
        await settleRequests(of: search)
        #expect(transport.recording.titleQueries == ["old", "new"])
        #expect(search.matchingListings.map(\.id) == ["new"])
    }
}

private actor TitleResponseGate {
    private var requests = 0
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func waitForFirstRequest() async {
        requests += 1
        guard requests == 1, !isOpen else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}
