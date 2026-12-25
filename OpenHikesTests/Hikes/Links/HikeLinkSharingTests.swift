//
//  HikeLinkSharingTests.swift
//  OpenHikesTests
//
//  The writes behind *Share Link* and *Stop Sharing Link*, against a stub
//  publisher: what the hike is left naming, which links are handed out
//  again, when a name may go, and that a hike's shares and stops happen in
//  turn.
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
    private let clock = HikeLinkTestClock()

    init() throws {
        context = try Fixture.modelContext()
        hike = Fixture.hike(in: context)
        try context.save()
    }

    private func sharing(_ publisher: StubHikeLinkPublisher) -> HikeLinkSharing {
        HikeLinkSharing(publisher: publisher, now: clock.reading)
    }

    private func source() -> HikeLinkDocument.Source {
        HikeLinkDocument.Source(hike: hike, route: hike.route, distanceMeters: hike.distanceMeters)
    }

    private func rows() throws -> [HikeShareLink] {
        try HikeShareLink.links(of: hike.id, in: context)
    }

    private func linkID(_ result: Result<String, HikeLinkFailure>) throws -> String {
        try result.get()
    }

    private func notes() throws -> [DeletedHikeLinks] {
        try context.fetch(FetchDescriptor<DeletedHikeLinks>())
    }

    /// Deletes the hike, leaving its note, and returns its id.
    private func deleteHike() throws -> UUID {
        let hikeID = hike.id
        context.insert(DeletedHikeLinks(hikeID: hikeID, deletedAt: clock.now))
        context.delete(hike)
        try context.save()
        return hikeID
    }

    /// Shares the hike and takes the confirmation back, as another device has
    /// the link until that arrives, then waits until its save is over.
    private func shareUnconfirmed(through publisher: StubHikeLinkPublisher) async throws -> String {
        let linkID = try await sharing(publisher).share(hike, source: source()).get()
        try rows().forEach { $0.isConfirmed = false }
        try context.save()
        afterTheSettleWindow()
        return linkID
    }

    private func insertRemoteLink(createdAt date: Date) throws {
        context.insert(HikeShareLink(linkID: HikeLink.makeID(), hikeID: hike.id, digest: "a", createdAt: date))
        try context.save()
    }

    private func pastTheLateRowWindow() {
        clock.now = clock.now.addingTimeInterval(HikeLinkSharing.lateRowSeconds + 1)
    }

    private func afterTheSettleWindow() {
        clock.now = clock.now.addingTimeInterval(HikeLinkSharing.settleSeconds + 1)
    }

    // MARK: Making a link

    @Test("a link is named on the hike, saved, and confirmed")
    func makesALink() async throws {
        let publisher = StubHikeLinkPublisher()
        let linkID = try linkID(await sharing(publisher).share(hike, source: source()))

        #expect(HikeLinkIDShape.matches(linkID))
        #expect(publisher.published == [linkID])
        #expect(try rows().map(\.linkID) == [linkID])
        #expect(try rows().first?.isConfirmed == true)
    }

    @Test("a phone that may not save a link is told so before anything is named")
    func accountRefused() async throws {
        let publisher = StubHikeLinkPublisher(accountFailure: .notSignedIn)
        let result = await sharing(publisher).share(hike, source: source())

        #expect(throws: HikeLinkFailure.notSignedIn) { try result.get() }
        #expect(try rows().isEmpty)
        #expect(publisher.events.isEmpty)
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

    @Test("a failed save is withdrawn at once, and its name kept, since the save can still land")
    func failedSaveKeepsItsName() async throws {
        let publisher = StubHikeLinkPublisher(publishFailure: .unreachable)
        let sharing = sharing(publisher)
        let result = await sharing.share(hike, source: source())

        #expect(throws: HikeLinkFailure.unreachable) { try result.get() }
        #expect(publisher.withdrawn.count == 1)
        let row = try #require(try rows().first)
        #expect(!row.isConfirmed)
        #expect(await sharing.stop(hike) == .stillSaving)
        #expect(try rows().count == 1)

        afterTheSettleWindow()
        #expect(await sharing.stop(hike) == nil)
        #expect(try rows().isEmpty)
    }

    @Test("an unconfirmed name is never handed out")
    func unconfirmedLinkIsNotReused() async throws {
        _ = await sharing(StubHikeLinkPublisher(publishFailure: .unreachable)).share(hike, source: source())
        let unconfirmed = try #require(try rows().first)

        let working = StubHikeLinkPublisher()
        let linkID = try linkID(await sharing(working).share(hike, source: source()))
        #expect(linkID != unconfirmed.linkID)
        #expect(try rows().count == 2)
    }

    @Test("a link stopped on another device while its save ran is withdrawn, not handed out", arguments: [true, false])
    func linkStoppedDuringTheSave(isRowGone: Bool) async throws {
        let gate = TestGate()
        let publisher = StubHikeLinkPublisher(gate: gate)
        let sharing = sharing(publisher)
        let share = Task { await sharing.share(hike, source: source()) }
        await settleDelegateHop(until: "the save is held") { gate.isHolding }
        for row in try rows() {
            if isRowGone { context.delete(row) } else { row.digest = "" }
        }
        try context.save()
        gate.open()
        let result = await share.value

        #expect(throws: HikeLinkFailure.unavailable) { try result.get() }
        #expect(publisher.withdrawn == [publisher.published])
        #expect(try rows().isEmpty)
    }

    @Test(
        "a deleted hike's link is taken back as soon as the save lands, even if it takes a retry",
        arguments: [nil, HikeLinkFailure.unreachable]
    )
    func hikeDeletedDuringTheSave(withdrawFailure: HikeLinkFailure?) async throws {
        let gate = TestGate()
        defer { gate.open() }
        let publisher = StubHikeLinkPublisher(withdrawFailure: withdrawFailure, gate: gate)
        let sharing = sharing(publisher)
        let share = Task { await sharing.share(hike, source: source()) }
        await settleDelegateHop(until: "the save is held") { gate.isHolding }
        let hikeID = try deleteHike()
        gate.open()
        let result = await share.value

        #expect(throws: HikeLinkFailure.unavailable) { try result.get() }
        #expect(publisher.withdrawn == [publisher.published])
        if withdrawFailure != nil {
            let fresh = ModelContext(context.container)
            #expect(try HikeShareLink.links(of: hikeID, in: fresh).map(\.isConfirmed) == [true])
            let retry = StubHikeLinkPublisher()
            await self.sharing(retry).sweep(in: fresh)
            #expect(retry.withdrawn == [publisher.published])
            #expect(try HikeShareLink.links(of: hikeID, in: fresh).isEmpty)
        } else {
            #expect(try HikeShareLink.links(of: hikeID, in: context).isEmpty)
        }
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
        let gate = TestGate()
        let withdrawGate = TestGate()
        defer { withdrawGate.open() }
        let publisher = StubHikeLinkPublisher(gate: gate, withdrawGate: withdrawGate)
        let sharing = sharing(publisher)
        // Two screens of the hike: the one that asked for the link, and the
        // one opened after it, which asks for the stop.
        let share = Task { await sharing.share(hike, source: source()) }
        await settleDelegateHop(until: "the save is held") { gate.isHolding }
        #expect(sharing.activity(of: hike.id) == .sharing)
        let stop = Task { await sharing.stop(hike) }
        await settleDelegateHop(until: "the stop is queued behind the save") {
            sharing.activity(of: hike.id) == .stopping
        }
        gate.open()
        let linkID = try linkID(await share.value)
        await settleDelegateHop(until: "the stop is held") { withdrawGate.isHolding }
        #expect(sharing.activity(of: hike.id) == .stopping)
        withdrawGate.open()
        #expect(await stop.value == nil)

        #expect(publisher.events == [.published(linkID), .withdrew([linkID])])
        #expect(try rows().isEmpty)
        #expect(sharing.activity(of: hike.id) == nil)
    }

    @Test("a stop keeps a name through the full wait from the sharing device’s date")
    func unsettledRowOutlivesAStop() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        let future = clock.now.addingTimeInterval(3600)
        try insertRemoteLink(createdAt: future)
        afterTheSettleWindow()
        #expect(await sharing.stop(hike) == .stillSaving)

        clock.now = future.addingTimeInterval(HikeLinkSharing.settleSeconds)
        #expect(await sharing.stop(hike) == .stillSaving)
        #expect(try rows().count == 1)

        clock.now = clock.now.addingTimeInterval(1)
        #expect(await sharing.stop(hike) == nil)
        #expect(try rows().isEmpty)
        #expect(publisher.withdrawn.count == 3)
    }

    @Test("an old row arriving from another device goes at the first stop")
    func settledRowGoesAtTheFirstStop() async throws {
        let publisher = StubHikeLinkPublisher()
        try insertRemoteLink(createdAt: clock.now.addingTimeInterval(-HikeLinkSharing.settleSeconds - 1))

        #expect(await sharing(publisher).stop(hike) == nil)
        #expect(try rows().isEmpty)
        #expect(publisher.withdrawn.count == 1)
    }
}

// MARK: Deleted hikes and the sweep

extension HikeLinkSharingTests {
    @Test("a deleted hike's links are stopped at once")
    func stopsADeletedHikesLinks() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        let linkID = try linkID(await sharing.share(hike, source: source()))
        let hikeID = try deleteHike()

        await sharing.stopLinks(ofDeletedHike: hikeID, in: context)
        #expect(publisher.withdrawn == [[linkID]])
        #expect(try HikeShareLink.links(of: hikeID, in: context).isEmpty)
        #expect(try notes().count == 1, "another link's row can still arrive")
    }

    @Test("a link's row that arrives after the deletion has its record withdrawn by the next sweep")
    func stopsALinkThatArrivesLate() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        let hikeID = try deleteHike()
        await sharing.stopLinks(ofDeletedHike: hikeID, in: context)
        await sharing.sweep(in: context)
        #expect(publisher.events.isEmpty)

        let late = HikeShareLink(linkID: HikeLink.makeID(), hikeID: hikeID, digest: "", createdAt: clock.now)
        late.isConfirmed = true
        let linkID = late.linkID
        context.insert(late)
        try context.save()

        await sharing.sweep(in: context)
        #expect(publisher.withdrawn == [[linkID]])
        #expect(try HikeShareLink.links(of: hikeID, in: context).isEmpty)
    }

    @Test("a deleted hike's note goes once no late row is expected, and not before")
    func noteGoesPastItsTime() async throws {
        let sharing = sharing(StubHikeLinkPublisher())
        _ = try deleteHike()
        clock.now = clock.now.addingTimeInterval(HikeLinkSharing.lateRowSeconds)
        await sharing.sweep(in: context)
        #expect(try notes().count == 1)

        clock.now = clock.now.addingTimeInterval(1)
        await sharing.sweep(in: context)
        #expect(try notes().isEmpty)
    }

    @Test("a note with no date, from an earlier build, is given the whole wait from when it is first read")
    func undatedNoteIsDated() async throws {
        let sharing = sharing(StubHikeLinkPublisher())
        _ = try deleteHike()
        try notes().forEach { $0.deletedAt = nil }
        try context.save()

        await sharing.sweep(in: context)
        #expect(try notes().map(\.deletedAt) == [clock.now])

        pastTheLateRowWindow()
        await sharing.sweep(in: context)
        #expect(try notes().isEmpty)
    }

    @Test("the sweep tries a deleted hike's links again until they are stopped")
    func sweepRetriesADeletion() async throws {
        _ = await sharing(StubHikeLinkPublisher()).share(hike, source: source())
        let hikeID = try deleteHike()

        // Past the wait for a late row, so only the link still there keeps
        // the note.
        pastTheLateRowWindow()
        await sharing(StubHikeLinkPublisher(withdrawFailure: .unreachable)).sweep(in: context)
        #expect(try notes().count == 1)

        await sharing(StubHikeLinkPublisher()).sweep(in: context)
        #expect(try notes().isEmpty)
        #expect(try HikeShareLink.links(of: hikeID, in: context).isEmpty)
    }

    @Test("the sweep lets go of unconfirmed links whose saves are over, and leaves every other link alone")
    func sweepLetsGoOfSettledUnconfirmedLinks() async throws {
        let publisher = StubHikeLinkPublisher()
        let sharing = sharing(publisher)
        let live = try linkID(await sharing.share(hike, source: source()))
        try insertRemoteLink(createdAt: clock.now.addingTimeInterval(-HikeLinkSharing.settleSeconds - 1))
        try insertRemoteLink(createdAt: clock.now)

        await sharing.sweep(in: context)
        #expect(try rows().map(\.createdAt) == [clock.now, clock.now])

        afterTheSettleWindow()
        await sharing.sweep(in: context)
        #expect(try rows().map(\.linkID) == [live])
    }

    @Test("the sweep confirms a link that is live, though its confirmation never came, and it is handed out again")
    func sweepConfirmsALiveLink() async throws {
        let publisher = StubHikeLinkPublisher()
        let linkID = try await shareUnconfirmed(through: publisher)

        let nextLaunch = sharing(publisher)
        await nextLaunch.sweep(in: context)
        #expect(publisher.withdrawn.isEmpty)
        #expect(try rows().map(\.isConfirmed) == [true])
        #expect(try await nextLaunch.share(hike, source: source()).get() == linkID)
    }

    @Test("the sweep leaves a link the server cannot answer for as it is")
    func sweepLeavesAnUnansweredLink() async throws {
        let linkID = try await shareUnconfirmed(through: StubHikeLinkPublisher())

        let unreachable = StubHikeLinkPublisher(existsFailure: .unreachable)
        await sharing(unreachable).sweep(in: context)
        #expect(unreachable.withdrawn.isEmpty)
        #expect(try rows().map(\.linkID) == [linkID])
        #expect(try rows().map(\.isConfirmed) == [false])
    }

    @Test(
        "the sweep deletes a stopped link whose save landed after the stop",
        arguments: [nil, HikeLinkFailure.unreachable]
    )
    func sweepFinishesAStop(withdrawFailure: HikeLinkFailure?) async throws {
        let failing = StubHikeLinkPublisher(publishFailure: .unreachable, withdrawFailure: withdrawFailure)
        _ = await sharing(failing).share(hike, source: source())
        #expect(await sharing(failing).stop(hike) == withdrawFailure ?? .stillSaving)
        let linkID = try #require(try rows().first).linkID

        let publisher = StubHikeLinkPublisher()
        try await publisher.publish(Data(), as: linkID)
        afterTheSettleWindow()
        await sharing(publisher).sweep(in: context)
        #expect(publisher.withdrawn == [[linkID]])
        #expect(try rows().isEmpty)
    }

    @Test("the sweep deletes a link that was stopped on one device and confirmed on another")
    func sweepDeletesAStoppedConfirmedLink() async throws {
        let publisher = StubHikeLinkPublisher()
        let linkID = try await sharing(publisher).share(hike, source: source()).get()
        try rows().forEach { $0.digest = "" }
        try context.save()

        await sharing(publisher).sweep(in: context)
        #expect(publisher.withdrawn == [[linkID]])
        #expect(try rows().isEmpty)
    }

    @Test("Share is free while the sweep asks for a link, and a stop that arrives meanwhile is finished")
    func sweepAsksOutsideTheTurn() async throws {
        let gate = TestGate()
        let publisher = StubHikeLinkPublisher(existsGate: gate)
        let linkID = try await shareUnconfirmed(through: publisher)
        let nextLaunch = sharing(publisher)
        let sweep = Task { await nextLaunch.sweep(in: context) }
        await settleDelegateHop(until: "the server is asked") { gate.isHolding }
        #expect(nextLaunch.activity(of: hike.id) == nil)
        try rows().forEach { $0.digest = "" }
        gate.open()
        await sweep.value

        #expect(publisher.withdrawn == [[linkID]])
        #expect(try rows().isEmpty)
    }
}

/// A clock a suite moves by hand.
@MainActor
final class HikeLinkTestClock {
    private static let start: TimeInterval = 1_780_000_000
    var now = Date(timeIntervalSince1970: start)

    /// The clock as `HikeLinkSharing` reads it.
    var reading: @MainActor () -> Date {
        { [weak self] in self?.now ?? .distantPast }
    }
}
