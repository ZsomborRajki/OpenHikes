//
//  WatchSentTrailRecoveryTests.swift
//  OpenHikesTests
//
//  A trail sent to the watch that never landed, or that the watch let go,
//  is sent again (#1992): the watch asks for each one its library lists as
//  sent and keeps no copy of, and the phone owes and reads each one again. A
//  hike the store no longer holds owes nothing more, and a launch on the
//  in-memory fallback, whose store holds none of them, neither answers nor
//  sends the watch a library that would take every copy off it. The watch's
//  half, which trails it asks for, is `WatchSentTrailShelfTests`, and which
//  ones the phone sends again is `WatchSentHikesTests`, both in the shared
//  package.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
@testable import OpenHikesShared
import SwiftData
import Testing

@MainActor
@Suite("Sent trails the watch lacks, sent again")
struct WatchSentTrailRecoveryTests {
    private struct ReadFailure: Error {}

    private let container: ModelContainer
    private let context: ModelContext
    private let defaults: UserDefaults

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = try #require(UserDefaults(suiteName: "watch-sent-trail-recovery-\(UUID().uuidString)"))
    }

    /// A hike in the store, sent, and handed over long ago, as the list
    /// keeps one whose trail a watch has since lost.
    private func handedOverLongAgo() throws -> Hike {
        let hike = Fixture.hike(in: context, title: "Last season's ridge")
        try context.save()
        var sent = WatchSentHikes()
        sent.send(SharedHikeSummary(watchRowOf: hike), at: .now.addingTimeInterval(-3600))
        sent.handedOver(hike.id, readAt: .now.addingTimeInterval(-3600), at: .now.addingTimeInterval(-3500))
        sent.store(in: defaults)
        return hike
    }

    private var owed: [UUID] {
        WatchSentHikes.stored(in: defaults).trailsOwed(sentBefore: .distantFuture)
    }

    @Test("a watch lacking a trail it lists as sent is sent it again, owed until the session takes it")
    func lackingWatchIsSentTheTrailAgain() throws {
        let hike = try handedOverLongAgo()
        let coordinator = WatchSessionCoordinator(container: container, defaults: defaults)

        coordinator.answer(WatchSentTrailRequest(hikeIDs: [hike.id, UUID()], librarySentAt: .now))

        // No session here takes it, so it stays owed: a launch that ends
        // before one does leaves it to the next.
        #expect(owed == [hike.id])
    }

    @Test("a request made under a library older than the copy handed over is left to that copy")
    func copyOnItsWayIsNotSentTwice() throws {
        let hike = try handedOverLongAgo()
        let coordinator = WatchSessionCoordinator(container: container, defaults: defaults)

        coordinator.answer(WatchSentTrailRequest(hikeIDs: [hike.id], librarySentAt: .now.addingTimeInterval(-3550)))

        #expect(owed.isEmpty)
    }

    @Test("a launch on the in-memory store answers no request and offers the watch no library")
    func inMemoryLaunchLeavesTheWatchAlone() throws {
        let hike = try handedOverLongAgo()
        let coordinator = WatchSessionCoordinator(container: container, defaults: defaults, storageIsDurable: false)

        coordinator.answer(WatchSentTrailRequest(hikeIDs: [hike.id], librarySentAt: .now))
        #expect(owed.isEmpty)

        var publication = WatchLibraryPublication(storageIsDurable: false)
        publication.offer(SharedHikeCatalog(hikes: []))
        publication.sentHikesChanged()
        var written: [WatchLibraryDigest] = []
        try publication.flush(defaults: defaults) { written.append($0) }
        #expect(!publication.isPending)
        #expect(written.isEmpty, "an empty library would take every trail sent off the watch")
    }

    @Test("a trail asked for whose hike is gone is owed no more")
    func goneHikeOwesNothing() async throws {
        let hike = try handedOverLongAgo()
        context.delete(hike)
        try context.save()
        let coordinator = WatchSessionCoordinator(container: container, defaults: defaults)

        coordinator.answer(WatchSentTrailRequest(hikeIDs: [hike.id], librarySentAt: .now))
        #expect(owed == [hike.id], "owed until the read says the hike is gone")

        await settleDelegateHop(until: "the read finds the hike gone") { owed.isEmpty }
        #expect(owed.isEmpty)
    }

    @Test("a sent trail's read tells a hike that is gone from one that could not be read")
    func readTellsGoneFromUnavailable() async throws {
        let hike = Fixture.hike(in: context, title: "Thumsee Loop")
        try context.save()

        let found = await WatchTrailPackaging.sentTrail(of: hike.id, from: container)
        let gone = await WatchTrailPackaging.sentTrail(of: UUID(), from: container)
        let failed = await WatchTrailPackaging.sentTrail(of: hike.id, from: container) { _, _ in
            throw ReadFailure()
        }

        guard case .package(let package) = found else {
            Issue.record("a hike in the store is read into a package")
            return
        }
        #expect(package.hikeID == hike.id)
        guard case .gone = gone else {
            Issue.record("a hike the store does not hold is gone")
            return
        }
        guard case .unavailable = failed else {
            Issue.record("a read that failed says nothing about the hike")
            return
        }
    }
}
