//
//  WatchSentHikesPublicationTests.swift
//  OpenHikesTests
//
//  The phone's half of *Send to Apple Watch* (#1992): a send is written down
//  where every library the watch is sent reads it, a removal takes it off,
//  the library goes again for either, and a hike sent is one row with the
//  same hike read by the next sweep. The watch's half, what it keeps and for
//  how long, is `WatchSentTrailShelfTests` in the shared package.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
@testable import OpenHikesShared
import SwiftData
import Testing

@MainActor
@Suite("Hikes sent to the watch, on the phone")
struct WatchSentHikesPublicationTests {
    private static func row(_ id: UUID = UUID(), name: String = "Last season's ridge") -> SharedHikeSummary {
        SharedHikeSummary(id: id, name: name, date: .now.addingTimeInterval(-86_400 * 400), distanceMeters: 12_000)
    }

    @Test("a hike sent is listed on every library the watch is sent from then on, past the newest fifty")
    func sentHikeIsListed() throws {
        let defaults = Scratch.defaults()
        let coordinator = WatchSessionCoordinator(container: try Fixture.modelContainer(), defaults: defaults)
        let old = Self.row()
        let newest = (0 ..< WatchLibraryDigest.hikeBudget).map { _ in Self.row(name: "Recent") }
        let catalog = SharedHikeCatalog(hikes: newest + [old])

        #expect(WatchSessionCoordinator.digest(of: catalog, defaults: defaults).sent.isEmpty)
        coordinator.sendToWatch(old)

        let digest = WatchSessionCoordinator.digest(of: catalog, defaults: defaults)
        #expect(digest.hikes.count == WatchLibraryDigest.hikeBudget)
        #expect(!digest.hikes.contains { $0.id == old.id })
        #expect(digest.sent.map(\.id) == [old.id])
        #expect(coordinator.sentHikeIDs.contains(old.id))
    }

    @Test("a send outlasts the launch, still owing its trail, and a removal takes the hike off the next library")
    func sendIsKeptAndRemoved() throws {
        let defaults = Scratch.defaults()
        let container = try Fixture.modelContainer()
        let hike = Self.row()
        WatchSessionCoordinator(container: container, defaults: defaults).sendToWatch(hike)

        // No session took the trail here, as none takes one from a phone
        // closed while it is read: the next launch finds it owed, to send.
        let relaunched = WatchSessionCoordinator(container: container, defaults: defaults)
        #expect(relaunched.sentHikeIDs.contains(hike.id))
        #expect(WatchSentHikes.stored(in: defaults).trailsOwed == [hike.id])
        relaunched.removeFromWatch(hike.id)

        #expect(!relaunched.sentHikeIDs.contains(hike.id))
        #expect(WatchSentHikes.stored(in: defaults).trailsOwed.isEmpty)
        let catalog = SharedHikeCatalog(hikes: [hike])
        #expect(WatchSessionCoordinator.digest(of: catalog, defaults: defaults).sent.isEmpty)
    }

    /// A recording recovered a second time on that launch has the id of the hike
    /// it was saved as, and deleting it asks for this.
    @Test("a launch on the in-memory store takes no hike off the watch")
    func inMemoryLaunchTakesNothingOff() throws {
        let defaults = Scratch.defaults()
        let container = try Fixture.modelContainer()
        let hike = Self.row()
        WatchSessionCoordinator(container: container, defaults: defaults).sendToWatch(hike)

        let fallback = WatchSessionCoordinator(container: container, defaults: defaults, storageIsDurable: false)
        fallback.removeFromWatch(hike.id)

        #expect(fallback.sentHikeIDs == [hike.id])
        let catalog = SharedHikeCatalog(hikes: [hike])
        #expect(WatchSessionCoordinator.digest(of: catalog, defaults: defaults).sent.map(\.id) == [hike.id])
    }

    @Test("a deleted hike leaves the library once a sweep after the send no longer holds it")
    func deletedHikeLeavesTheLibrary() throws {
        let defaults = Scratch.defaults()
        let coordinator = WatchSessionCoordinator(container: try Fixture.modelContainer(), defaults: defaults)
        let hike = Self.row()
        coordinator.sendToWatch(hike)

        let before = SharedHikeCatalog(hikes: [], writtenAt: .distantPast)
        #expect(WatchSessionCoordinator.digest(of: before, defaults: defaults).sent.map(\.id) == [hike.id])
        let after = SharedHikeCatalog(hikes: [], writtenAt: .now.addingTimeInterval(1))
        #expect(WatchSessionCoordinator.digest(of: after, defaults: defaults).sent.isEmpty)
    }

    @Test("a change to the hikes sent makes a library already offered pending, and nothing before one")
    func sentHikesChangeResendsTheLibrary() throws {
        let defaults = Scratch.defaults()
        var publication = WatchLibraryPublication()
        publication.sentHikesChanged()
        #expect(!publication.isPending, "no library to send yet; the first one reads the list anyway")

        publication.offer(SharedHikeCatalog(hikes: []))
        try publication.flush(defaults: defaults) { _ in /* taken */ }
        #expect(!publication.isPending)

        publication.sentHikesChanged()
        #expect(publication.isPending)
    }

    @Test("a hike sent from its screen is the row the next sweep reads for it")
    func sentRowIsTheSweptRow() async throws {
        let container = try Fixture.modelContainer()
        let hike = Fixture.hike(in: container.mainContext, title: "Thumsee Loop")
        try container.mainContext.save()
        let coordinator = HikeIntentCoordinator(recorder: Fixture.recorder(in: container), container: container)

        let swept = try await HikeEntityQueryTests.catalog(publishedBy: coordinator)
        #expect(swept.hikes == [SharedHikeSummary(hike)])
    }
}
