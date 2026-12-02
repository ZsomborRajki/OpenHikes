//
//  HikeLinkSharingTests.swift
//  OpenHikesTests
//
//  The writes behind *Share Link* and *Stop Sharing Link*, against a stub
//  publisher: what the hike is left naming, which links are handed out
//  again, and that a hike's shares and stops happen in turn.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("A hike's links")
@MainActor
struct HikeLinkSharingTests {
    // MARK: Fixtures

    private let context: ModelContext
    private let hike: Hike
    private let clock = Clock()

    init() throws {
        context = try Fixture.modelContext()
        hike = Fixture.hike(in: context)
        try context.save()
    }

    private func sharing(_ publisher: StubHikeLinkPublisher) -> HikeLinkSharing {
        let ticks = clock
        return HikeLinkSharing(publisher: publisher, now: { ticks.now })
    }

    private func source() -> HikeLinkDocument.Source {
        HikeLinkDocument.Source(hike: hike, route: hike.route, distanceMeters: hike.distanceMeters, places: [])
    }

    private func rows() throws -> [HikeShareLink] {
        try HikeShareLink.links(of: hike.id, in: context)
    }

    private func linkID(_ result: Result<String, HikeLinkFailure>) throws -> String {
        try result.get()
    }

    // MARK: Making a link

    @Test("a link is named on the hike, saved, and confirmed")
    func makesALink() async throws {
        let publisher = StubHikeLinkPublisher()
        let linkID = try linkID(await sharing(publisher).share(hike, source: source()))

        #expect(HikeLink.isID(linkID))
        #expect(publisher.published == [linkID])
        #expect(try rows().map(\.linkID) == [linkID])
        #expect(try rows().first?.isConfirmed == true)
    }

    @Test("the unchanged hike hands out the same link while its record is there, and saves nothing")
    func reusesALiveLink() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        let first = try linkID(await sharing.share(hike, source: source()))
        let second = try linkID(await sharing.share(hike, source: source()))

        #expect(first == second)
        #expect(publisher.published.count == 1)
        #expect(try rows().count == 1)
    }

    @Test("a link whose record is gone is never handed out: its name goes, and a new link is made")
    func replacesADeadLink() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        let first = try linkID(await sharing.share(hike, source: source()))
        publisher.takeDown(first)
        let second = try linkID(await sharing.share(hike, source: source()))

        #expect(second != first)
        #expect(try rows().map(\.linkID) == [second])
    }

    @Test("a changed hike gets a new link, and keeps the old one's name to stop it")
    func changedHikeGetsANewLink() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        _ = await sharing.share(hike, source: source())
        hike.customName = "Ridge Loop at Dawn"
        _ = await sharing.share(hike, source: source())

        #expect(publisher.published.count == 2)
        #expect(try rows().map(\.linkID) == publisher.published)
    }

    @Test("a failed save is withdrawn at once, and its name let go once it is gone")
    func failedSaveIsWithdrawn() async throws {
        let publisher = StubHikeLinkPublisher(publishFailure: .unreachable)
        let result = await sharing(publisher).share(hike, source: source())

        #expect(throws: HikeLinkFailure.unreachable) { try result.get() }
        #expect(publisher.withdrawn.count == 1)
        #expect(try rows().isEmpty)
    }

    @Test("a failed save that cannot be withdrawn stays named, and is never handed out")
    func unconfirmedLinkStaysNamed() async throws {
        let failing = StubHikeLinkPublisher(publishFailure: .unreachable, withdrawFailure: .unreachable)
        _ = await sharing(failing).share(hike, source: source())
        let unconfirmed = try #require(try rows().first)
        #expect(!unconfirmed.isConfirmed)

        let working = StubHikeLinkPublisher()
        let linkID = try linkID(await sharing(working).share(hike, source: source()))
        #expect(linkID != unconfirmed.linkID)
        #expect(try rows().count == 2)
    }

    @Test("a row let go elsewhere while its save ran has its record withdrawn, not handed out")
    func rowLetGoDuringTheSave() async throws {
        let gate = HikeLinkPublishGate()
        let publisher = StubHikeLinkPublisher(gate: gate)
        let sharing = sharing(publisher)
        let share = Task { await sharing.share(hike, source: source()) }
        await gate.waitForArrival()
        for row in try rows() { context.delete(row) }
        try context.save()
        await gate.open()
        let result = await share.value

        #expect(throws: HikeLinkFailure.unavailable) { try result.get() }
        #expect(publisher.withdrawn == [publisher.published])
    }

    // MARK: Stopping

    @Test("Stop Sharing deletes every record the hike names, then lets the names go")
    func stopsEveryLink() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        _ = await sharing.share(hike, source: source())
        hike.customName = "Renamed"
        _ = await sharing.share(hike, source: source())

        #expect(await sharing.stop(hike) == nil)
        #expect(publisher.withdrawn == [publisher.published])
        #expect(try rows().isEmpty)
    }

    @Test("a stop that fails keeps every name, so it can be tried again")
    func failedStopKeepsTheNames() async throws {
        _ = await sharing(StubHikeLinkPublisher()).share(hike, source: source())
        let failure = await sharing(StubHikeLinkPublisher(withdrawFailure: .notSignedIn)).stop(hike)

        #expect(failure == .notSignedIn)
        #expect(try rows().count == 1)
    }

    @Test("a stop asked for while a save runs waits for it, so the record it deletes is the one that landed")
    func stopWaitsForTheSave() async throws {
        let gate = HikeLinkPublishGate()
        let publisher = StubHikeLinkPublisher(gate: gate)
        let sharing = sharing(publisher)
        // Two screens of the hike: the one that asked for the link, and the
        // one opened after it, which asks for the stop.
        let share = Task { await sharing.share(hike, source: source()) }
        await gate.waitForArrival()
        #expect(sharing.isBusy(hike.id))
        let stop = Task { await sharing.stop(hike) }
        await settleDelegateHop(until: "the stop is queued behind the save") { sharing.operations(for: hike.id) == 2 }
        await gate.open()
        let linkID = try linkID(await share.value)
        _ = await stop.value

        #expect(publisher.events == [.published(linkID), .withdrew([linkID])])
        #expect(try rows().isEmpty)
        #expect(!sharing.isBusy(hike.id))
    }

    @Test("a row another device may still be saving keeps its name past a stop, until its save has settled")
    func unsettledRowOutlivesAStop() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        context.insert(HikeShareLink(linkID: HikeLink.makeID(), hikeID: hike.id, digest: "", createdAt: clock.now))
        try context.save()

        #expect(await sharing.stop(hike) == nil)
        #expect(try rows().count == 1)

        clock.now = clock.now.addingTimeInterval(HikeLinkSharing.settleSeconds + 1)
        #expect(await sharing.stop(hike) == nil)
        #expect(try rows().isEmpty)
        #expect(publisher.withdrawn.count == 2)
    }
}

/// A clock a suite moves by hand.
@MainActor
private final class Clock {
    private static let start: TimeInterval = 1_780_000_000
    var now = Date(timeIntervalSince1970: start)
}
