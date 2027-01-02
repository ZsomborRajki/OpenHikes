//
//  CommunityUploadQueueingTests+TwoDevices.swift
//  OpenHikesTests
//
//  Another device's upload whose name arrives through iCloud while this device
//  is sending its own. Both copies may be public, so neither name may be lost.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension CommunityUploadQueueingTests {
    private static let ownID = "submission-7"
    private static let otherID = "submission-elsewhere"

    /// Sends an upload of `hike`'s photographs during which another device's
    /// name arrives.
    private func sendBesideAnother(
        _ kind: CommunityUploadKind,
        of hike: Hike,
        isQueued: Bool = true,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> CommunitySendOutcome {
        await CommunityUploadQueueing.send(
            kind,
            submissionID: Self.ownID,
            photoIDs: hike.photos.map(\.id),
            of: hike,
            save: save,
            uploading: {
                hike[keyPath: kind.submission] = Self.otherID
                hike[keyPath: kind.result] = "result-elsewhere"
                guard isQueued else {
                    throw CommunityQueueingFailure(submissionID: Self.ownID, failure: .unreachable)
                }
                return Self.ownID
            }
        )
    }

    // MARK: Before the upload

    @Test("a hike another device has shared by the time its photographs are ready is not uploaded")
    func aShareThatArrivesFirstStopsTheUpload() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = StubCommunityTransport()

        let outcome = await CommunityPublisher.share(hike, authorName: "Anna", transport: transport) { context in
            hike.communitySubmissionID = Self.otherID
            try context.save()
        }

        #expect(outcome == .refused(.alreadyShared))
        #expect(transport.recording.submissions.isEmpty)
        #expect(hike.communitySubmissionID == Self.otherID)
        #expect(hike.pendingCommunityQueueing == nil)
        #expect(!context.hasChanges)
    }

    // MARK: During the upload

    @Test("an upload that lands beside another device's leaves the hike naming that one", arguments: [
        CommunityUploadKind.route, .photos,
    ])
    func anotherDevicesNameIsNotReplaced(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]

        let outcome = await sendBesideAnother(kind, of: hike)

        #expect(outcome == .submitted)
        #expect(hike[keyPath: kind.submission] == Self.otherID)
        #expect(hike[keyPath: kind.result] == "result-elsewhere")
        #expect(kind.pendingSubmissionID(of: hike) == nil)
        let areMarked = hike.photos.allSatisfy(\.hasBeenSentToCommunity)
        #expect(areMarked)
        let request = try #require(
            kind == .route ? CommunityWithdrawal(hike: hike) : CommunityWithdrawal(contributedPhotosOf: hike)
        )
        #expect(request.submissionID == Self.otherID)
        #expect(request.others.map(\.submissionID) == [Self.ownID])
    }

    @Test("an upload that lands beside another device's without its notice is still to be finished", arguments: [
        CommunityUploadKind.route, .photos,
    ])
    func aMissingNoticeStaysOwed(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]

        let outcome = await sendBesideAnother(kind, of: hike, isQueued: false)
        #expect(outcome == .unfinished(.unreachable))
        #expect(hike[keyPath: kind.submission] == Self.otherID)
        #expect(kind.pendingSubmissionID(of: hike) == Self.ownID)

        let transport = StubCommunityTransport()
        #expect(await CommunityUploadQueueing.finish(kind, hike: hike, transport: transport) == .submitted)
        #expect(transport.recording.queueAttempts == [kind: [Self.ownID]])
        #expect(hike[keyPath: kind.submission] == Self.otherID)
        #expect(kind.pendingSubmissionID(of: hike) == nil)
    }

    /// The photographs are in one store and the name in another, as in
    /// ``columnsAreSavedBeforeTheNameGoes()``.
    @Test("an upload beside another device's is written down before this device lets go of its name")
    func theCopyIsListedBeforeItsNameGoes() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]
        var saved: [[Bool]] = []

        _ = await sendBesideAnother(.photos, of: hike) { context in
            saved.append([hike.photos.allSatisfy(\.hasBeenSentToCommunity), hike.unansweredPhotoUpload != nil])
            try context.save()
        }

        #expect(saved == [[false, true], [true, true], [true, false]])
    }

    // MARK: After it

    /// Finished after the other copy arrived, with no photograph to remember it
    /// by. Read back off the disk, because a removal is asked for long after.
    @Test("a removal request names both copies of a hike, and the published name of each")
    func theRequestNamesBothCopies() async throws {
        let sandbox = try StoreSandbox()
        try await sandbox.withStore { context in
            let hike = Fixture.hike(in: context)
            _ = await sendBesideAnother(.route, of: hike)
        }
        try sandbox.withStore { context in
            let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first)
            let request = try #require(CommunityWithdrawal(hike: hike))
            let lines = request.body.components(separatedBy: "\n")

            #expect(lines.contains("Copies of the hike: 2. The status is that of the first one below."))
            #expect(lines.contains("CommunityHike: result-elsewhere"))
            #expect(lines.contains("CommunityHikeSubmission: \(Self.otherID)"))
            #expect(lines.contains(
                "CommunityHike: \(CommunityUploadKind.route.publishedName(forSubmission: Self.ownID)) (a guess)"
            ))
            #expect(lines.contains("CommunityHikeSubmission: \(Self.ownID)"))
            #expect(lines.contains("Every copy is to go, unless the hiker says otherwise above."))
            #expect(lines.contains("A copy after the first may be gone already."))
            #expect(!request.body.contains("set"))
            #expect(request.statusValue == "Published")
            #expect(request.statusFooter == "Other hikers can find this hike now.")
        }
    }

    @Test("a hike shared once is asked about without a word of other copies")
    func oneCopyIsOneCopy() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        await land(.route, Self.ownID, holding: [], on: hike)

        let request = try #require(CommunityWithdrawal(hike: hike))

        #expect(request.submissionID == Self.ownID)
        #expect(request.others.isEmpty)
        #expect(!request.body.contains("Copies of the hike"))
    }
}
