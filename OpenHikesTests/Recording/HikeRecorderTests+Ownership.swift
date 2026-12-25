//
//  HikeRecorderTests+Ownership.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeRecorderTests {
    /// A synced draft is indistinguishable from an unowned draft without a
    /// journal. Browsing its map can create a sidecar on the receiving phone.
    private func foreignDraft(withLocalTiles: Bool) throws -> (UUID, HikePhoto) {
        let photo = HikePhoto(capturedAt: clock.now)
        let hike = Hike(title: "Other phone's recording", distanceMeters: 0, isRecording: true)
        hike.photos = [photo]
        container.mainContext.insert(hike)
        if withLocalTiles {
            hike.autoSavedTileKeys = ["osm/16/34567/22345"]
        }
        try container.mainContext.save()
        return (hike.id, photo)
    }

    private func expectForeignDraft(_ id: UUID, photo: HikePhoto) throws {
        let fresh = ModelContext(container)
        let hike = try Fixture.hike(id, in: fresh)
        #expect(hike.isRecording)
        #expect(hike.photos == [photo])
    }

    @Test("empty-journal recovery preserves unknown drafts and photos", arguments: [false, true])
    func emptyJournalPreservesForeignDraft(withLocalTiles: Bool) async throws {
        let (id, photo) = try foreignDraft(withLocalTiles: withLocalTiles)
        let hikeRecorder = makeRecorder()

        await hikeRecorder.recoverOpenSession()

        #expect(hikeRecorder.phase == .idle)
        try expectForeignDraft(id, photo: photo)
    }

    @Test("Start preserves a foreign draft received after launch", arguments: [false, true])
    func startPreservesForeignDraft(withLocalTiles: Bool) async throws {
        let hikeRecorder = makeRecorder()
        await hikeRecorder.recoverOpenSession()
        let (id, photo) = try foreignDraft(withLocalTiles: withLocalTiles)

        await hikeRecorder.start()

        #expect(hikeRecorder.phase == .waitingForFix)
        #expect(hikeRecorder.currentHike?.id != id)
        try expectForeignDraft(id, photo: photo)
    }

    @Test("recovering a local journal preserves other devices' drafts", arguments: [false, true])
    func localRecoveryPreservesForeignDraft(withLocalTiles: Bool) async throws {
        let localID = UUID()
        try await leaveJournal(of: localID, fixes: [])
        let (id, photo) = try foreignDraft(withLocalTiles: withLocalTiles)
        let hikeRecorder = makeRecorder()

        await hikeRecorder.recoverOpenSession(automaticallyResume: false)

        #expect(hikeRecorder.phase == .paused)
        #expect(hikeRecorder.currentHike?.id == localID)
        try expectForeignDraft(id, photo: photo)
    }

    @Test("recovering a matching journal claims an unowned draft", arguments: [false, true])
    func localJournalClaimsUnownedDraft(withLocalTiles: Bool) async throws {
        let (localID, photo) = try foreignDraft(withLocalTiles: withLocalTiles)
        try await leaveJournal(of: localID, fixes: [])
        let orphan = Fixture.hike(in: container.mainContext) { hike in
            hike.isRecording = true
            hike.ownsRecordingDraft = true
        }
        let orphanID = orphan.id
        try container.mainContext.save()
        let hikeRecorder = makeRecorder()

        await hikeRecorder.recoverOpenSession(automaticallyResume: false)

        #expect(hikeRecorder.phase == .paused)
        try expectForeignDraft(localID, photo: photo)
        let fresh = ModelContext(container)
        let claims = try fresh.fetch(FetchDescriptor<HikeLocalState>())
        #expect(claims.map(\.hikeID) == [localID])
        #expect(claims.first?.ownsRecordingDraft == true)
        #expect(try fresh.fetch(FetchDescriptor<Hike>()).allSatisfy { $0.id != orphanID })

        // The claim is durable even if a later launch loses the journal.
        try hikeRecorder.deleteOrphanedRecordingHikes(except: localID)
        try expectForeignDraft(localID, photo: photo)
        try hikeRecorder.deleteOrphanedRecordingHikes()
        #expect(try ModelContext(container).fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    @Test("a refused unowned claim preserves the draft and its prior sidecar", arguments: [false, true])
    func failedOwnershipClaimRollsBack(withLocalTiles: Bool) async throws {
        let (localID, photo) = try foreignDraft(withLocalTiles: withLocalTiles)
        try await leaveJournal(of: localID, fixes: [])
        let hikeRecorder = makeRecorder(saveModelContext: { _ in throw InjectedPersistenceError() })

        await hikeRecorder.recoverOpenSession(automaticallyResume: false)

        #expect(hikeRecorder.phase == .unreadableJournal(), "to be tried again, and not started over")
        try container.mainContext.save()
        try expectForeignDraft(localID, photo: photo)
        let claims = try ModelContext(container).fetch(FetchDescriptor<HikeLocalState>())
        #expect(claims.count == (withLocalTiles ? 1 : 0))
        #expect(claims.allSatisfy { !$0.ownsRecordingDraft })
        if withLocalTiles {
            #expect(claims.first?.autoSavedTileKeys == ["osm/16/34567/22345"])
        }
    }

    /// Signing out of iCloud takes a draft as it takes any hike, and leaves the
    /// row and the journal. The recovery makes the draft again over the row.
    @Test("a refused recovery of a draft that went missing keeps the row it left")
    func refusedRecoveryKeepsTheRowOfAMissingDraft() async throws {
        let missingID = UUID()
        let row = HikeLocalState(hikeID: missingID)
        row.autoSavedTileKeys = ["osm/16/34567/22345"]
        row.ownsRecordingDraft = true
        container.mainContext.insert(row)
        try container.mainContext.save()
        try await leaveJournal(of: missingID, fixes: [])
        let hikeRecorder = makeRecorder(saveModelContext: { _ in throw InjectedPersistenceError() })

        await hikeRecorder.recoverOpenSession(automaticallyResume: false)
        try container.mainContext.save()

        let fresh = ModelContext(container)
        #expect(try fresh.fetch(FetchDescriptor<Hike>()).isEmpty)
        let rows = try fresh.fetch(FetchDescriptor<HikeLocalState>())
        #expect(rows.map(\.autoSavedTileKeys) == [["osm/16/34567/22345"]])
        #expect(rows.first?.ownsRecordingDraft == true)
    }

    /// The journal was read, and says that the draft is this phone's.
    @Test("discarding a recording whose claim was refused takes its draft")
    func discardTakesADraftWhoseClaimWasRefused() async throws {
        let (localID, _) = try foreignDraft(withLocalTiles: false)
        try await leaveJournal(of: localID, fixes: [])
        var refuses = true
        let hikeRecorder = makeRecorder(saveModelContext: { context in
            if refuses { throw InjectedPersistenceError() }
            try context.save()
        })
        await hikeRecorder.recoverOpenSession(automaticallyResume: false)
        #expect(hikeRecorder.phase == .unreadableJournal())
        #expect(hikeRecorder.currentHike?.id == localID)
        refuses = false

        await hikeRecorder.discard()

        #expect(hikeRecorder.phase == .idle)
        #expect(hikeRecorder.currentHike == nil)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    @Test("a refused new recording leaves no ownership claim")
    func failedStartRemovesOwnershipClaim() async throws {
        let hikeRecorder = makeRecorder(saveModelContext: { _ in throw InjectedPersistenceError() })

        await hikeRecorder.start()

        guard case .failed = hikeRecorder.phase else {
            Issue.record("the injected save failure must refuse Start")
            return
        }
        try container.mainContext.save()
        let fresh = ModelContext(container)
        #expect(try fresh.fetch(FetchDescriptor<Hike>()).isEmpty)
        #expect(try fresh.fetch(FetchDescriptor<HikeLocalState>()).isEmpty)
    }
}
