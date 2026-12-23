//
//  HikeDraftDeletionTests.swift
//  OpenHikesDataTests
//
//  Which rows the hikes list may offer a Delete swipe for. `isRecording`
//  travels through CloudKit and ``HikeLocalState/ownsRecordingDraft`` does not,
//  so a draft can arrive on a reinstalled app with nothing local behind it. The
//  launch sweep skips it on purpose and recovery has no journal, so only the
//  list can remove it.
//

import Foundation
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Hike draft deletion")
struct HikeDraftDeletionTests {
    @Test("a finished hike is deletable")
    func finishedHikeIsDeletable() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        #expect(hike.canBeDeletedFromLibrary(currentHikeID: nil))
        #expect(hike.canBeDeletedFromLibrary(currentHikeID: UUID()))
        #expect(!hike.isAbandonedRecordingDraft(currentHikeID: nil))
    }

    /// Protected by identity rather than by the flag, which goes false before
    /// the recorder lets go of the hike.
    @Test("the recording this device is running cannot be deleted")
    func liveRecordingIsProtected() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.isRecording = true }

        #expect(!hike.canBeDeletedFromLibrary(currentHikeID: hike.id))
        #expect(!hike.isAbandonedRecordingDraft(currentHikeID: hike.id))
    }

    @Test("the hike being saved cannot be deleted while the recorder holds it")
    func savingHikeIsProtected() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.isRecording = false }

        #expect(!hike.canBeDeletedFromLibrary(currentHikeID: hike.id))
    }

    /// The launch sweep owns this one, and the list must not race it.
    @Test("a draft this device has claimed is left to the sweep")
    func ownedDraftIsLeftToTheSweep() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.isRecording = true
            hike.ownsRecordingDraft = true
        }
        try context.save()

        #expect(!hike.canBeDeletedFromLibrary(currentHikeID: nil))
        #expect(!hike.isAbandonedRecordingDraft(currentHikeID: nil))
    }

    /// What a reinstall leaves behind.
    @Test("an abandoned draft with no local claim is deletable")
    func abandonedDraftIsDeletable() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.isRecording = true }
        try context.save()

        #expect(
            !hike.ownsRecordingDraft,
            "no journal was ever recovered for this draft on this device"
        )
        #expect(hike.isAbandonedRecordingDraft(currentHikeID: nil))
        #expect(hike.canBeDeletedFromLibrary(currentHikeID: nil))
    }

    /// On purpose: the predicate that routes taps to the recording screen still
    /// calls the draft active.
    @Test("deletion and navigation disagree about an abandoned draft")
    func deletionNoLongerFollowsNavigation() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.isRecording = true }
        try context.save()

        #expect(hike.belongsToActiveRecording(currentHikeID: nil))
        #expect(hike.canBeDeletedFromLibrary(currentHikeID: nil))
    }

    /// Another phone's live draft looks the same as an abandoned one, because
    /// the claim that would tell them apart is device-local. Deleting it is
    /// still allowed: the hiker confirms it.
    @Test("a draft claimed only after the fact stops being deletable")
    func claimingADraftProtectsIt() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.isRecording = true }
        try context.save()

        #expect(hike.canBeDeletedFromLibrary(currentHikeID: nil))

        hike.ownsRecordingDraft = true
        try context.save()

        #expect(!hike.canBeDeletedFromLibrary(currentHikeID: nil))
    }
}
