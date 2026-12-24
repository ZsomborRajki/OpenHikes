//
//  WatchSentTrailRecoveryTests.swift
//  OpenHikesTests
//
//  A trail sent to the watch that never landed, or that the watch let go,
//  is sent again. Which trails the watch asks for is `WatchSentTrailShelfTests`,
//  and which ones the phone sends again `WatchSentHikesTests`, both in the
//  shared package.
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
    private let container: ModelContainer
    private let context: ModelContext
    private let defaults: UserDefaults

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = Scratch.defaults()
    }

    /// When the copy ``takenLongAgo()`` lists was read: a date that loses its
    /// last bit as seconds since 1970.
    private let readAt = Date(
        timeIntervalSinceReferenceDate: (Date.now.timeIntervalSinceReferenceDate - 3500).rounded().nextUp
    )

    /// A hike in the store, sent, and its trail taken by the session long ago,
    /// as the list keeps one whose trail a watch has since lost.
    private func takenLongAgo() throws -> Hike {
        let hike = Fixture.hike(in: context, title: "Last season's ridge")
        try context.save()
        var sent = WatchSentHikes()
        sent.send(SharedHikeSummary(watchRowOf: hike), at: .now.addingTimeInterval(-3600))
        sent.sessionTook(WatchSentTrailStamp(hikeID: hike.id, readAt: readAt))
        sent.store(in: defaults)
        return hike
    }

    private var owed: [UUID] { WatchSentHikes.stored(in: defaults).trailsOwed }

    @Test("a watch lacking a trail it lists as sent has it read again, owed until the session takes it")
    func lackingWatchIsSentTheTrailAgain() async throws {
        let hike = try takenLongAgo()
        // With the junction warnings on, reading a trail asks its graph.
        defaults.set(true, forKey: SettingsSwitch.junctionWarnings.key)
        let graph = CountingTrailGraphProvider(graph: JunctionFixture.fork)
        let coordinator = WatchSessionCoordinator(container: container, defaults: defaults, trailGraph: graph)

        coordinator.answer(WatchSentTrailRequest(hikeIDs: [hike.id, UUID()], librarySentAt: .now))

        // No session here takes it, so it stays owed: a launch that ends
        // before one does leaves it to the next.
        #expect(owed == [hike.id])
        await settleDelegateHop(until: "the trail is read again") { await graph.fetchCount() > 0 }
    }

    @Test("a request made under a library older than the copy taken is left to that copy")
    func copyOnItsWayIsNotSentTwice() throws {
        let hike = try takenLongAgo()
        let coordinator = WatchSessionCoordinator(container: container, defaults: defaults)

        coordinator.answer(WatchSentTrailRequest(hikeIDs: [hike.id], librarySentAt: .now.addingTimeInterval(-3550)))

        #expect(owed.isEmpty)
    }

    @Test("a launch on the in-memory store answers no request")
    func inMemoryLaunchAnswersNoRequest() throws {
        let hike = try takenLongAgo()
        let coordinator = WatchSessionCoordinator(container: container, defaults: defaults, storageIsDurable: false)

        coordinator.answer(WatchSentTrailRequest(hikeIDs: [hike.id], librarySentAt: .now))
        #expect(owed.isEmpty)
    }

    @Test("a copy the session could not deliver is owed again, by the stamp it crossed with")
    func failedCopyIsOwedAgain() throws {
        let hike = try takenLongAgo()
        let coordinator = WatchSessionCoordinator(container: container, defaults: defaults)
        func fail(copyReadAt date: Date) throws {
            let package = WatchTrailPackage(
                hikeID: hike.id,
                title: hike.title,
                tintHex: "#2E7D32",
                totalDistanceMeters: hike.distanceMeters,
                points: [],
                sentAt: date
            )
            let message = try WatchLink.message(sentTrail: package)
            coordinator.sentTrailTransferFailed(try #require(WatchLink.sentTrailStamp(in: message)))
        }

        try fail(copyReadAt: readAt.addingTimeInterval(-60))
        #expect(owed.isEmpty, "a copy cancelled for the one taken since")
        try fail(copyReadAt: readAt)
        #expect(owed == [hike.id])
    }
}
