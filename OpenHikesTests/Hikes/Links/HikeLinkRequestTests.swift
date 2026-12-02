//
//  HikeLinkRequestTests.swift
//  OpenHikesTests
//
//  *Share Link* and *Stop Sharing Link* against a stub publisher: the order
//  the writes happen in, what the hike is left naming, and what the alerts
//  are asked to show.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing

@Suite("Share Link")
@MainActor
struct HikeLinkRequestTests {
    // MARK: Fixtures

    private let context: ModelContext
    private let hike: Hike
    private let copies = Copies()

    init() throws {
        context = try Fixture.modelContext()
        hike = Fixture.hike(in: context)
        try context.save()
    }

    private func source() -> HikeLinkDocument.Source {
        HikeLinkDocument.Source(hike: hike, route: hike.route, distanceMeters: hike.distanceMeters, places: [])
    }

    private func makeRequest() -> HikeLinkRequest {
        let sink = copies
        return HikeLinkRequest(copy: { sink.values.append($0) })
    }

    // MARK: Making a link

    @Test("a link is saved, confirmed on the hike, copied and shown")
    func makesALink() async throws {
        let publisher = StubLinkPublisher()
        let request = makeRequest()
        await request.share(hike, source: source(), publisher: publisher).value

        let link = try #require(hike.shareLinks.first)
        #expect(hike.shareLinks.count == 1)
        #expect(link.isConfirmed)
        #expect(HikeLink.isID(link.id))
        #expect(publisher.published == [link.id])
        #expect(request.stage == .ready)
        #expect(copies.values == ["https://openhikes.app/\(link.id)"])
        #expect(request.link == copies.values.first)
    }

    @Test("sharing the unchanged hike again hands out the same link and saves nothing")
    func reusesALink() async {
        let publisher = StubLinkPublisher()
        await makeRequest().share(hike, source: source(), publisher: publisher).value
        await makeRequest().share(hike, source: source(), publisher: publisher).value

        #expect(publisher.published.count == 1)
        #expect(hike.shareLinks.count == 1)
        #expect(Set(copies.values).count == 1)
    }

    @Test("a renamed hike gets a new link, and keeps the old one's name to stop it")
    func changedHikeGetsANewLink() async {
        let publisher = StubLinkPublisher()
        await makeRequest().share(hike, source: source(), publisher: publisher).value
        hike.customName = "Ridge Loop at Dawn"
        await makeRequest().share(hike, source: source(), publisher: publisher).value

        #expect(publisher.published.count == 2)
        #expect(hike.shareLinks.map(\.id) == publisher.published)
        let confirmed = hike.shareLinks.filter(\.isConfirmed)
        #expect(confirmed.count == 2)
    }

    @Test("a failed save is withdrawn at once, its name let go, and the failure shown")
    func failedSaveIsWithdrawn() async {
        let publisher = StubLinkPublisher(publishFailure: .unreachable)
        let request = makeRequest()
        await request.share(hike, source: source(), publisher: publisher).value

        #expect(request.stage == .failed(.unreachable))
        #expect(publisher.withdrawn.count == 1)
        #expect(hike.shareLinks.isEmpty)
        #expect(copies.values.isEmpty)
    }

    @Test("a failed save that cannot be withdrawn stays named, and is never handed out")
    func unconfirmedLinkStaysNamed() async throws {
        let failing = StubLinkPublisher(publishFailure: .unreachable, withdrawFailure: .unreachable)
        await makeRequest().share(hike, source: source(), publisher: failing).value
        let unconfirmed = try #require(hike.shareLinks.first)
        #expect(!unconfirmed.isConfirmed)
        #expect(hike.isSharedByLink)

        let working = StubLinkPublisher()
        await makeRequest().share(hike, source: source(), publisher: working).value
        #expect(working.published.count == 1)
        #expect(working.published.first != unconfirmed.id)
        #expect(hike.shareLinks.count == 2)
    }

    @Test("a link carries the hike's name to the share sheet, and closing it rests the request")
    func closeRests() async {
        let request = makeRequest()
        await request.share(hike, source: source(), publisher: StubLinkPublisher()).value
        #expect(request.linkTitle == hike.displayTitle)
        request.close()
        #expect(request.stage == .idle)
    }

    @Test("a request overtaken by another shows nothing of its own, and its link is still kept")
    func overtakenRequest() async {
        let request = makeRequest()
        let publisher = StubLinkPublisher { await MainActor.run { request.askToStop() } }
        await request.share(hike, source: source(), publisher: publisher).value

        #expect(request.stage == .confirmingStop)
        #expect(copies.values.isEmpty)
        #expect(hike.shareLinks.first?.isConfirmed == true)
    }

    // MARK: Stopping

    @Test("Stop Sharing deletes every record the hike names, then lets the names go")
    func stopsEveryLink() async {
        let publisher = StubLinkPublisher()
        await makeRequest().share(hike, source: source(), publisher: publisher).value
        hike.customName = "Renamed"
        await makeRequest().share(hike, source: source(), publisher: publisher).value

        let request = makeRequest()
        request.askToStop()
        #expect(request.isConfirmingStop)
        await request.stop(hike, publisher: publisher)

        #expect(publisher.withdrawn == [publisher.published])
        #expect(hike.shareLinks.isEmpty)
        #expect(!hike.isSharedByLink)
        #expect(request.stage == .idle)
    }

    @Test("a stop that fails keeps every name, so it can be tried again")
    func failedStopKeepsTheNames() async {
        await makeRequest().share(hike, source: source(), publisher: StubLinkPublisher()).value
        let request = makeRequest()
        await request.stop(hike, publisher: StubLinkPublisher(withdrawFailure: .notSignedIn))

        #expect(request.stage == .failed(.notSignedIn))
        #expect(hike.shareLinks.count == 1)
    }
}

/// What the request copied, in order.
@MainActor
private final class Copies {
    var values: [String] = []
}

/// A publisher that saves nothing, and says what it was asked.
nonisolated private final class StubLinkPublisher: HikeLinkPublishing {
    private struct Calls {
        var published: [String] = []
        var withdrawn: [[String]] = []
    }

    private let calls = Mutex(Calls())
    private let publishFailure: HikeLinkFailure?
    private let withdrawFailure: HikeLinkFailure?
    private let onPublish: @Sendable () async -> Void

    init(
        publishFailure: HikeLinkFailure? = nil,
        withdrawFailure: HikeLinkFailure? = nil,
        onPublish: @escaping @Sendable () async -> Void = { /* nothing */ }
    ) {
        self.publishFailure = publishFailure
        self.withdrawFailure = withdrawFailure
        self.onPublish = onPublish
    }

    var published: [String] { calls.withLock(\.published) }
    var withdrawn: [[String]] { calls.withLock(\.withdrawn) }

    @concurrent
    func publish(_: Data, as linkID: String) async throws(HikeLinkFailure) {
        calls.withLock { $0.published.append(linkID) }
        await onPublish()
        if let publishFailure { throw publishFailure }
    }

    @concurrent
    func withdraw(_ linkIDs: [String]) async throws(HikeLinkFailure) {
        calls.withLock { $0.withdrawn.append(linkIDs) }
        if let withdrawFailure { throw withdrawFailure }
    }
}
