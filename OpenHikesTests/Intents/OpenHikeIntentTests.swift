//
//  OpenHikeIntentTests.swift
//  OpenHikesTests
//
//  What "open this hike" asks of ``HikeOpenRequests`` from outside the view tree.
//  From the link on it is a widget's tap, with nothing of its own to test, and what
//  the feed underneath promises a reader is `EventFeedTests`'.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

@Suite("Opening a hike from outside the view tree")
@MainActor
struct OpenHikeIntentTests {
    @Test("a request arrives as a link the widget's own router understands")
    func requestIsAWidgetDeepLink() async throws {
        let requests = HikeOpenRequests()
        let reader = FeedReader(requests.links())
        let id = UUID()

        requests.open(hikeID: id)
        await settleDelegateHop(until: "the link to be read") { !reader.received.isEmpty }

        let url = try #require(reader.received.last)
        #expect(TrailWidgetDeepLink.destination(from: url) == .hike(id))
    }

    @Test("the same hike asked for twice is two requests, and a different one its own")
    func eachAskIsARequest() async {
        let requests = HikeOpenRequests()
        let reader = FeedReader(requests.links())
        let first = UUID()
        let second = UUID()

        requests.open(hikeID: first)
        requests.open(hikeID: first)
        requests.open(hikeID: second)
        await settleDelegateHop(until: "all three links to be read") { reader.received.count == 3 }

        let destinations = reader.received.map(TrailWidgetDeepLink.destination(from:))
        #expect(destinations == [.hike(first), .hike(first), .hike(second)])
    }

    /// A launch must not act on a stale link.
    @Test("a request made before anyone listened is not replayed")
    func nothingIsReplayedToALateListener() async {
        let requests = HikeOpenRequests()
        let early = UUID()
        let late = UUID()

        requests.open(hikeID: early)
        let reader = FeedReader(requests.links())
        requests.open(hikeID: late)
        await settleDelegateHop(until: "the later link to be read") { !reader.received.isEmpty }

        #expect(reader.received.map(TrailWidgetDeepLink.destination(from:)) == [.hike(late)])
    }
    /// Asking for a dependency nothing registered traps, so both intents that open
    /// a hike have to read the override first.
    @Test("an intent a suite performs sends its request to the suite's own feed")
    func overrideIsReadFirst() {
        let requests = HikeOpenRequests()
        HikeIntentContext.$openRequestsOverride.withValue(requests) {
            #expect(OpenHikeIntent().requests === requests)
            #expect(RecordAlongTrailIntent().requests === requests)
        }
    }
}
