//
//  HikeLocalStateTests.swift
//  OpenHikesTests
//
//  The sidecar that keeps this device's tile inventory out of iCloud.
//
//  Worth its own suite because the failure it prevents is silent and
//  expensive. ``TileOwnership`` builds the tile claim set from exactly these
//  two arrays, and `TileCache.trimCache(claimedBy:)` deletes whatever no hike
//  claims — so a claim that fails to persist, or one left behind after its
//  hike is gone, is either a user's offline maps deleted or a cache that never
//  shrinks again. Neither shows up as an error.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

@MainActor
@Suite("Hike local state")
struct HikeLocalStateTests {
    private func context() throws -> ModelContext {
        try Fixture.modelContext()
    }

    /// The baseline: the passthroughs on ``Hike`` reach the other store and
    /// come back with what was written.
    @Test("the tile columns write through to the sidecar and read back")
    func passthroughsRoundTrip() throws {
        let context = try context()
        let hike = Fixture.hike(in: context)

        hike.autoSavedTileKeys = ["osm/16/9/9@2.0"]
        hike.offlineDownloads = [
            OfflineDownloadRecord(providerID: "osm", maxZoom: 14, savedTileKeys: ["osm/14/1/1@2.0"])
        ]
        try context.save()

        #expect(hike.autoSavedTileKeys == ["osm/16/9/9@2.0"])
        #expect(hike.offlineDownloads.first?.savedTileKeys == ["osm/14/1/1@2.0"])
        #expect(hike.hasStoredTiles)
    }

    /// A hike that has never saved a tile has no sidecar row at all — the
    /// reads answer from defaults instead of materialising one. Otherwise
    /// opening the hikes list would insert a row per hike.
    @Test("reading a hike that has stored nothing creates no row")
    func readingDoesNotCreateARow() throws {
        let context = try context()
        let hike = Fixture.hike(in: context)

        #expect(hike.autoSavedTileKeys.isEmpty)
        #expect(hike.offlineDownloads.isEmpty)
        #expect(!hike.hasStoredTiles)

        let rows = try context.fetch(FetchDescriptor<HikeLocalState>())
        #expect(rows.isEmpty)
    }

    /// The first write is what brings the row into existence, and only one.
    @Test("writing twice reuses the one row")
    func writingReusesOneRow() throws {
        let context = try context()
        let hike = Fixture.hike(in: context)

        hike.autoSavedTileKeys = ["a"]
        hike.offlineDownloads = [OfflineDownloadRecord(providerID: "osm", maxZoom: 12)]
        try context.save()

        let rows = try context.fetch(FetchDescriptor<HikeLocalState>())
        #expect(rows.count == 1)
        #expect(rows.first?.hikeID == hike.id)
    }

    /// A fetch that fails is not a missing row. Read as one, a write made
    /// while the unmirrored store cannot answer would insert a second row
    /// beside the one already saved, and a later read would find whichever
    /// came first: the write is dropped instead, and the saved row kept.
    @Test("a write while the lookup fails adds no second row")
    func writingWhileTheLookupFailsAddsNoRow() throws {
        struct LookupFailed: Error {}
        let container = try Fixture.modelContainer()
        let id: UUID
        do {
            let context = ModelContext(container)
            let hike = Fixture.hike(in: context)
            id = hike.id
            hike.autoSavedTileKeys = ["saved"]
            try context.save()
        }

        let context = ModelContext(container)
        let refetched = try #require(
            try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
        )
        try HikeLocalState.$lookupFault.withValue(.init(LookupFailed())) {
            refetched.offlineDownloads = [OfflineDownloadRecord(providerID: "osm", maxZoom: 12)]
            #expect(throws: LookupFailed.self) { try HikeLocalState.forHike(id, in: context) }
            try context.save()
        }

        let rows = try ModelContext(container).fetch(FetchDescriptor<HikeLocalState>())
        #expect(rows.count == 1)
        #expect(rows.first?.autoSavedTileKeys == ["saved"])
        #expect(rows.first?.offlineDownloads.isEmpty == true)
    }

    /// Two hikes are two rows. A shared one would have every hike claiming
    /// every tile, which would make the trim sweep nothing forever.
    @Test("each hike gets its own row")
    func rowsAreNotSharedBetweenHikes() throws {
        let context = try context()
        let first = Fixture.hike(in: context, title: "First")
        let second = Fixture.hike(in: context, title: "Second")

        first.autoSavedTileKeys = ["first"]
        second.autoSavedTileKeys = ["second"]
        try context.save()

        #expect(first.autoSavedTileKeys == ["first"])
        #expect(second.autoSavedTileKeys == ["second"])
        #expect(try context.fetch(FetchDescriptor<HikeLocalState>()).count == 2)
    }

    /// The leak the delete path exists to close: nothing cascades across two
    /// stores, so a sidecar outliving its hike goes on claiming tiles that no
    /// screen can ever show.
    @Test("deleting a hike's local state removes the row")
    func deletingLocalStateRemovesTheRow() throws {
        let context = try context()
        let hike = Fixture.hike(in: context)
        hike.autoSavedTileKeys = ["osm/16/9/9@2.0"]
        try context.save()
        #expect(try context.fetch(FetchDescriptor<HikeLocalState>()).count == 1)

        hike.deleteLocalState()
        context.delete(hike)
        try context.save()

        #expect(try context.fetch(FetchDescriptor<HikeLocalState>()).isEmpty)
    }

    /// A hike that was never inserted has nowhere to put a claim, and must not
    /// pretend otherwise. The fixture in `Fixture` inserts before it
    /// configures for exactly this reason.
    @Test("a hike with no context reports defaults and stores nothing")
    func detachedHikeStoresNothing() throws {
        let context = try context()
        let detached = Hike(title: "Never inserted", distanceMeters: 100)

        detached.autoSavedTileKeys = ["ignored"]
        detached.ownsRecordingDraft = true

        #expect(detached.autoSavedTileKeys.isEmpty)
        #expect(!detached.ownsRecordingDraft)
        #expect(try context.fetch(FetchDescriptor<HikeLocalState>()).isEmpty)
    }

    /// The sidecar survives a save/refetch, which is the whole point of it
    /// being a store rather than a cache.
    @Test("a refetched hike still finds its claims")
    func claimsSurviveARefetch() throws {
        let container = try Fixture.modelContainer()
        let id: UUID
        do {
            let context = ModelContext(container)
            let hike = Fixture.hike(in: context)
            id = hike.id
            hike.autoSavedTileKeys = ["osm/16/9/9@2.0"]
            try context.save()
        }

        let context = ModelContext(container)
        let refetched = try #require(
            try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
        )
        #expect(refetched.autoSavedTileKeys == ["osm/16/9/9@2.0"])
    }

    /// Any rollback that abandons a first local write detaches the inserted
    /// row. The hike survives, so its next write must resolve an attached row.
    @Test("a rolled-back sidecar insertion does not keep serving the cached row")
    func rolledBackSidecarCanBeWrittenAgain() throws {
        let context = try context()
        let hike = Fixture.hike(in: context)
        try context.save()
        hike.autoSavedTileKeys = ["abandoned"]
        let abandoned = try #require(hike.localState)

        context.rollback()
        #expect(abandoned.modelContext == nil)
        #expect(hike.autoSavedTileKeys.isEmpty)
        hike.autoSavedTileKeys = ["retried"]
        try context.save()

        let fresh = ModelContext(context.container)
        let rows = try fresh.fetch(FetchDescriptor<HikeLocalState>())
        #expect(rows.count == 1)
        #expect(rows.first?.autoSavedTileKeys == ["retried"])
    }

    /// The walk in progress lives beside the tile claims: device-local, so a
    /// second device never shows it half-drawn.
    @Test("the walk in progress round-trips through the sidecar")
    func walkInProgressRoundTrips() throws {
        let container = try Fixture.modelContainer()
        let id: UUID
        var record: TrailWalkRecord
        do {
            let context = ModelContext(container)
            let hike = Fixture.hike(in: context)
            id = hike.id
            record = TrailWalkRecord(hikeID: hike.id, routeDistanceMeters: 1000, startedAt: .now)
            record.coverage.record(distance: 10)
            record.coverage.record(distance: 250)
            record.pause(at: .now.addingTimeInterval(60))
            hike.walkInProgress = record
            try context.save()
        }

        let context = ModelContext(container)
        let refetched = try #require(
            try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
        )
        let stored = try #require(refetched.walkInProgress)
        #expect(stored.coverage.intervals == [10, 250])
        #expect(stored.phase == .paused)
        #expect(stored.hikeID == id)
        #expect(stored.routeDistanceMeters == 1000)
    }

    /// A composite column is saved one column per member, so this is the
    /// store's own answer and not `Codable`'s. The second match after the
    /// fetch turns the walk only if what a turn is measured from came back
    /// too: measured from the first, it would be 40 m.
    @Test("the way a walk is going, and what a turn counts from, round-trip through the sidecar")
    func walkDirectionRoundTrips() throws {
        let container = try Fixture.modelContainer()
        let id: UUID
        do {
            let context = ModelContext(container)
            let hike = Fixture.hike(in: context)
            id = hike.id
            var record = TrailWalkRecord(hikeID: hike.id, routeDistanceMeters: 1000, startedAt: .now)
            record.coverage.record(distance: 900)
            record.coverage.record(distance: 400)
            hike.walkInProgress = record
            try context.save()
        }

        let context = ModelContext(container)
        let refetched = try #require(
            try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
        )
        var stored = try #require(refetched.walkInProgress)
        #expect(stored.coverage.direction == .towardsStart)
        stored.coverage.record(distance: 440)
        #expect(stored.coverage.direction == .towardsStart)
        stored.coverage.record(distance: 480)
        #expect(stored.coverage.direction == .towardsEnd)
    }

    /// The member beside what a turn counts from: how good that fix was. The
    /// backstep after the fetch is no turn for two fixes good to 60 m only if
    /// it came back; read as a fix that said nothing, 100 m would be one.
    @Test("how good the fix a turn counts from was round-trips through the sidecar")
    func walkTurnAccuracyRoundTrips() throws {
        let container = try Fixture.modelContainer()
        let id: UUID
        do {
            let context = ModelContext(container)
            let hike = Fixture.hike(in: context)
            id = hike.id
            var record = TrailWalkRecord(hikeID: hike.id, routeDistanceMeters: 2000, startedAt: .now)
            record.coverage.record(distance: 400, accuracy: 60)
            record.coverage.record(distance: 1000, accuracy: 60)
            hike.walkInProgress = record
            try context.save()
        }

        let context = ModelContext(container)
        let refetched = try #require(
            try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
        )
        var stored = try #require(refetched.walkInProgress)
        #expect(stored.coverage.direction == .towardsEnd)
        stored.coverage.record(distance: 900, accuracy: 60)
        #expect(stored.coverage.direction == .towardsEnd)
        stored.coverage.record(distance: 880, accuracy: 60)
        #expect(stored.coverage.direction == .towardsStart)
    }

    @Test("a hike with nothing walked reports no walk without creating a row")
    func noWalkCreatesNoRow() throws {
        let context = try context()
        let hike = Fixture.hike(in: context)
        #expect(hike.walkInProgress == nil)
        #expect(try context.fetch(FetchDescriptor<HikeLocalState>()).isEmpty)
    }

    @Test("deleting a hike's local state drops its walk in progress")
    func deletingLocalStateDropsTheWalk() throws {
        let context = try context()
        let hike = Fixture.hike(in: context)
        hike.walkInProgress = TrailWalkRecord(hikeID: hike.id, routeDistanceMeters: 1000, startedAt: .now)
        try context.save()
        #expect(try context.fetch(FetchDescriptor<HikeLocalState>()).count == 1)

        hike.deleteLocalState()
        context.delete(hike)
        try context.save()

        #expect(try context.fetch(FetchDescriptor<HikeLocalState>()).isEmpty)
    }

    /// ``Hike/mergeOfflineDownload(_:)`` reads and writes the array through
    /// the passthrough, so it is worth checking it still collapses records
    /// rather than accumulating them now that the array lives elsewhere.
    @Test("merging downloads still collapses records through the sidecar")
    func mergingDownloadsWorksThroughThePassthrough() throws {
        let context = try context()
        let hike = Fixture.hike(in: context)

        hike.mergeOfflineDownload(
            OfflineDownloadRecord(providerID: "osm", maxZoom: 14, savedTileKeys: ["a"])
        )
        hike.mergeOfflineDownload(
            OfflineDownloadRecord(providerID: "osm", maxZoom: 14, savedTileKeys: ["b"])
        )

        #expect(hike.offlineDownloads.count == 1)
        #expect(hike.offlineDownloads.first?.savedTileKeys == ["a", "b"])
    }
}
