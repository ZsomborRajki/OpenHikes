//
//  CommunityUploadQueueingTests+SentPhotos.swift
//  OpenHikesTests
//
//  Which photographs count as sent once an upload turns out to be gone. Left
//  marked, they start struck off in the form that offers to send them again,
//  and one that another upload holds as well must stay marked, or it would go
//  up twice.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension CommunityUploadQueueingTests {
    private static let setID = "set-1"

    /// Lands an upload of `photos`, with its notice or without.
    private func land(
        _ kind: CommunityUploadKind,
        _ submissionID: String,
        holding photos: [HikePhoto],
        on hike: Hike,
        isQueued: Bool = true
    ) async {
        _ = await CommunityUploadQueueing.send(
            kind,
            submissionID: submissionID,
            photoIDs: photos.map(\.id),
            of: hike,
            save: { try $0.save() },
            uploading: {
                guard isQueued else {
                    throw CommunityQueueingFailure(submissionID: submissionID, failure: .unreachable)
                }
                return submissionID
            }
        )
    }

    private func sent(_ hike: Hike) -> Set<UUID> { CommunityPublisher.alreadySentPhotoIDs(of: hike) }

    // MARK: Gone before its notice

    /// The form is open, with what was sent struck off as it was built.
    @Test("the open form offers a vanished set again, and nothing else that was struck off")
    func theOpenFormFollowsAVanishedSet() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let (published, vanished, unwanted) = (HikePhoto(), HikePhoto(), HikePhoto())
        hike.photos = [published, vanished, unwanted]
        await land(.photos, "set-0", holding: [published], on: hike)
        await land(.photos, Self.setID, holding: [published, vanished], on: hike, isQueued: false)
        #expect(sent(hike) == [published.id, vanished.id])
        let transport = StubCommunityTransport()
        transport.queueingScript = [.unreachable, .uploadGone]

        let retried = await CommunityPhotoShareSheet.finish(
            hike,
            excluding: sent(hike).union([unwanted.id]),
            transport: transport
        )
        #expect(retried.outcome == .unfinished(.unreachable))
        #expect(retried.excluded == [published.id, vanished.id, unwanted.id])

        let gone = await CommunityPhotoShareSheet.finish(hike, excluding: retried.excluded, transport: transport)
        #expect(gone.outcome == .refused(.uploadGone))
        #expect(gone.excluded == [published.id, unwanted.id])
        #expect(sent(hike) == [published.id], "it is in the set that landed before")
    }

    /// The hike's columns went to disk and the name of the upload was never let
    /// go of, so the next launch asks after it, and it has been declined. They
    /// are in two stores, so the list of its photographs may not have arrived.
    @Test(
        "an upload the app was closed over as it was recorded gives its photographs back",
        arguments: [CommunityUploadKind.route, .photos], [true, false]
    )
    func recordingCutShort(_ kind: CommunityUploadKind, hasTheList: Bool) async throws {
        let sandbox = try StoreSandbox()
        try await sandbox.withStore { context in
            let hike = Fixture.hike(in: context)
            let photo = HikePhoto()
            hike.photos = [photo]
            _ = await CommunityUploadQueueing.send(
                kind,
                submissionID: Self.setID,
                photoIDs: [photo.id],
                of: hike,
                save: { context in
                    if !hasTheList { hike.sentCommunityPhotos = [] }
                    if hike[keyPath: kind.unanswered] != nil { try context.save() }
                },
                uploading: { Self.setID }
            )
            context.rollback()
        }

        try await sandbox.withStore { context in
            let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first)
            #expect(sent(hike).count == 1)
            #expect(hike.sentCommunityPhotos.count == (hasTheList ? 1 : 0))
            let transport = StubCommunityTransport()
            transport.holdsSubmissionResult = .success(false)

            let outcome = await CommunityUploadQueueing.finish(
                kind,
                hike: hike,
                transport: transport,
                now: .now.addingTimeInterval(CommunityUploadQueueing.settleSeconds + 1)
            )

            #expect(outcome == .refused(.uploadNeverArrived))
            #expect(sent(hike).isEmpty)
        }
    }

    @Test("the open form offers a vanished set again when only its name was kept")
    func theOpenFormKnowsTheSetByItsName() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]
        await land(.photos, Self.setID, holding: hike.photos, on: hike, isQueued: false)
        let list = try #require(hike.sentCommunityPhotos.first)
        hike.sentCommunityPhotos = []
        hike.unansweredPhotoUpload = UnansweredCommunityUpload(
            submissionID: list.submissionID,
            photoIDs: list.photoIDs,
            lastSentAt: list.sentAt
        )
        let transport = StubCommunityTransport()
        transport.queueingScript = [.uploadGone]

        let gone = await CommunityPhotoShareSheet.finish(hike, excluding: sent(hike), transport: transport)

        #expect(gone.outcome == .refused(.uploadGone))
        #expect(gone.excluded.isEmpty)
        #expect(sent(hike).isEmpty)
    }

    // MARK: Gone while it waited

    /// Asked for days later as a rule, so what the upload held is read back off
    /// the disk.
    @Test("a reset gives the photographs of a declined upload back", arguments: [
        CommunityUploadKind.route, .photos,
    ])
    func aResetGivesThePhotographsBack(_ kind: CommunityUploadKind) async throws {
        let sandbox = try StoreSandbox()
        try await sandbox.withStore { context in
            let hike = Fixture.hike(in: context)
            hike.photos = [HikePhoto(), HikePhoto()]
            await land(kind, Self.setID, holding: hike.photos, on: hike)
        }
        try sandbox.withStore { context in
            let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first)
            #expect(sent(hike).count == 2)
            #expect(CommunityWaitingCheck.forget(kind, submissionID: Self.setID, of: hike))
        }
        try sandbox.withStore { context in
            let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first)
            #expect(hike.photos.count == 2)
            #expect(sent(hike).isEmpty)
        }
    }

    @Test("a photograph in both of a hike's uploads stays sent until both are gone", arguments: [
        [CommunityUploadKind.route, .photos], [.photos, .route],
    ])
    func twoUploadsHoldThePhotograph(_ order: [CommunityUploadKind]) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let photo = HikePhoto()
        hike.photos = [photo]
        await land(.route, "submission-7", holding: [photo], on: hike)
        await land(.photos, Self.setID, holding: [photo], on: hike)
        let (first, second) = (order[0], order[1])

        #expect(CommunityUploadCheck.forget(first, of: hike) { try $0.save() })
        #expect(sent(hike) == [photo.id])
        #expect(CommunityUploadCheck.forget(second, of: hike) { try $0.save() })
        #expect(sent(hike).isEmpty)
    }

    /// Another device's upload, or one from before this device kept a list: its
    /// photographs are marked, and nothing here says by which.
    @Test("a mark this device cannot account for stays")
    func anUnknownMarkStays() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        var elsewhere = HikePhoto()
        elsewhere.sentToCommunityAt = Date(timeIntervalSince1970: 1_700_000_000)
        let (own, removed) = (HikePhoto(), HikePhoto())
        hike.photos = [elsewhere, own, removed]
        hike.communityPhotoSubmissionID = "set-elsewhere"

        #expect(CommunityWaitingCheck.forget(.photos, submissionID: "set-elsewhere", of: hike))
        #expect(sent(hike) == [elsewhere.id])

        await land(.photos, Self.setID, holding: [elsewhere, own, removed], on: hike)
        hike.removePhoto(id: removed.id)
        #expect(CommunityWaitingCheck.forget(.photos, submissionID: Self.setID, of: hike))
        #expect(sent(hike) == [elsewhere.id])
        #expect(hike.photos.map(\.id) == [elsewhere.id, own.id])
    }

    @Test("a refused reset leaves the photographs sent, and the next one gives them back")
    func aRefusedResetKeepsTheMarks() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]
        await land(.photos, Self.setID, holding: hike.photos, on: hike)
        let marked = hike.photos

        let reset = CommunityWaitingCheck.forget(.photos, submissionID: Self.setID, of: hike) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
        #expect(!reset)
        #expect(hike.photos == marked)

        #expect(CommunityWaitingCheck.forget(.photos, submissionID: Self.setID, of: hike))
        #expect(sent(hike).isEmpty)
    }

    /// Read as holding nothing, the upload would be forgotten and its
    /// photographs left marked, with nothing to reset them by.
    @Test("a reset that cannot read this device's row changes nothing")
    func aResetWithoutTheRowChangesNothing() async throws {
        struct LookupFailed: Error {}
        let container = try Fixture.modelContainer()
        let context = ModelContext(container)
        let sender = Fixture.hike(in: context)
        sender.photos = [HikePhoto()]
        await land(.photos, Self.setID, holding: sender.photos, on: sender)
        let hike = try #require(try ModelContext(container).fetch(FetchDescriptor<Hike>()).first)

        let reset = HikeLocalState.$lookupFault.withValue(.init(LookupFailed())) {
            CommunityWaitingCheck.forget(.photos, submissionID: Self.setID, of: hike)
        }
        #expect(!reset)
        #expect(hike.communityPhotoSubmissionID == Self.setID)

        #expect(CommunityWaitingCheck.forget(.photos, submissionID: Self.setID, of: hike))
        #expect(sent(hike).isEmpty)
    }
}
