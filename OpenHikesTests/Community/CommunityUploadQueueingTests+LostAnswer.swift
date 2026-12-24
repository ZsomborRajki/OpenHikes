//
//  CommunityUploadQueueingTests+LostAnswer.swift
//  OpenHikesTests
//
//  What a hike remembers of an upload nobody answered for, and what finishing
//  it comes to: the copy that landed is queued and never sent again, and a hike
//  whose upload never landed is back to where it can be shared.
//

import CloudKit
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension CommunityUploadQueueingTests {
    private static let uploadID = "submission-7"
    /// Long enough after a send that nothing of it can still be on its way.
    private static var later: Date { .now.addingTimeInterval(CommunityUploadQueueing.settleSeconds + 1) }

    /// Sends an upload of `kind` with one photograph, whose answer is lost.
    private func loseTheAnswer(
        to kind: CommunityUploadKind,
        of hike: Hike,
        failure: CommunityFailure = .unreachable
    ) async -> CommunitySendOutcome {
        let photo = HikePhoto()
        hike.photos.append(photo)
        return await CommunityUploadQueueing.send(
            kind,
            submissionID: Self.uploadID,
            photoIDs: [photo.id],
            of: hike,
            save: { try $0.save() },
            uploading: { throw CommunityUnansweredUpload(failure: failure) }
        )
    }

    private func queueAttempts(_ kind: CommunityUploadKind, on transport: StubCommunityTransport) -> [String] {
        switch kind {
        case .route: transport.recording.queueAttempts
        case .photos: transport.recording.photoQueueAttempts
        }
    }

    private func isUnfinished(_ outcome: CommunitySendOutcome) -> Bool {
        guard case .unfinished = outcome else { return false }
        return true
    }

    // MARK: The answer is lost

    /// The whole way down, over the real transport: what was saved is what the
    /// hike holds, and it is not offered for sharing again.
    @Test("a hike whose upload got no answer keeps the name it was sent under")
    func lostAnswerKeepsTheName() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(1), to: hike)
        let database = ScriptedCommunityDatabase()
        database.loseAnswer(toNextSaveOf: CommunitySchema.submissionType)

        let outcome = await CommunityPublisher.share(
            hike,
            authorName: "Anna",
            transport: database.transport,
            store: sandbox.store
        )

        let sent = try #require(database.saved.first?.recordName)
        #expect(outcome == .unfinished(.unreachable))
        #expect(hike.pendingCommunityQueueing == sent)
        #expect(hike.communitySubmissionID == sent, "for the hiker's other devices")
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt == nil }, "nobody knows whether they arrived")

        let again = await CommunityPublisher.share(
            hike,
            authorName: "Anna",
            transport: database.transport,
            store: sandbox.store
        )
        #expect(again == .refused(.alreadyShared))
        #expect(database.saved.count == 1)
    }

    @Test("a contribution whose upload got no answer keeps the name it was sent under")
    func lostPhotoAnswerKeepsTheName() async throws {
        let context = try Fixture.modelContext()
        let sandbox = PhotoStoreSandbox()
        let hike = Fixture.hike(in: context)
        await sandbox.add(capturedAt: PhotoDiscoveryFixture.captureTimes(1), to: hike)
        let database = ScriptedCommunityDatabase()
        database.loseAnswer(toNextSaveOf: CommunitySchema.photoSubmissionType)

        let outcome = await CommunityPhotoPublisher.contribute(
            hike,
            to: Self.target,
            authorName: "Bern",
            transport: database.transport,
            store: sandbox.store
        )

        let sent = try #require(database.saved.first?.recordName)
        #expect(outcome == .unfinished(.unreachable))
        #expect(hike.pendingCommunityPhotoQueueing == sent)
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt == nil })
    }

    /// Two copies are what this is all for, and the first one's name is the
    /// only way to it.
    @Test("nothing is sent over an upload nobody has answered for", arguments: [CommunityUploadKind.route, .photos])
    func secondSendIsHeldBack(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await loseTheAnswer(to: kind, of: hike)
        var uploads = 0

        let outcome = await CommunityUploadQueueing.send(
            kind,
            submissionID: "submission-8",
            photoIDs: [],
            of: hike,
            save: { try $0.save() },
            uploading: {
                uploads += 1
                return "submission-8"
            }
        )

        #expect(isUnfinished(outcome), "the form turns to finishing")
        #expect(uploads == 0)
        #expect(kind.pendingSubmissionID(of: hike) == Self.uploadID)
    }

    /// Without its name on disk an upload could leave a copy nobody can find.
    @Test("an upload whose name cannot be saved is not sent", arguments: [CommunityUploadKind.route, .photos])
    func unsavedNameSendsNothing(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        var uploads = 0

        let outcome = await CommunityUploadQueueing.send(
            kind,
            submissionID: Self.uploadID,
            photoIDs: [],
            of: hike,
            save: { _ in throw CocoaError(.fileWriteNoPermission) },
            uploading: {
                uploads += 1
                return Self.uploadID
            }
        )

        #expect(!isUnfinished(outcome))
        #expect(uploads == 0)
        #expect(kind.pendingSubmissionID(of: hike) == nil)
    }

    /// The write is dropped without a word when this device's row cannot be
    /// fetched, and the save after it succeeds.
    @Test("an upload whose name is not written down is not sent", arguments: [CommunityUploadKind.route, .photos])
    func droppedNameSendsNothing(_ kind: CommunityUploadKind) async throws {
        struct LookupFailed: Error {}
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        var uploads = 0

        let outcome = await HikeLocalState.$lookupFault.withValue(.init(LookupFailed())) {
            await CommunityUploadQueueing.send(
                kind,
                submissionID: Self.uploadID,
                photoIDs: [],
                of: hike,
                save: { try $0.save() },
                uploading: {
                    uploads += 1
                    return Self.uploadID
                }
            )
        }

        guard case .refused = outcome else {
            Issue.record("Expected a refusal, got \(outcome)")
            return
        }
        #expect(uploads == 0)
        #expect(hike[keyPath: kind.submission] == nil)
    }

    // MARK: It had landed

    @Test("finishing queues an upload that had landed", arguments: [CommunityUploadKind.route, .photos])
    func finishingAnUploadThatLanded(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await loseTheAnswer(to: kind, of: hike)
        let transport = StubCommunityTransport()

        let outcome = await CommunityUploadQueueing.finish(kind, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        let recording = transport.recording
        #expect(recording.submissionChecks == [Self.uploadID])
        #expect(queueAttempts(kind, on: transport) == [Self.uploadID])
        #expect(recording.submissions.isEmpty)
        #expect(recording.photoDrafts.isEmpty)
        #expect(hike[keyPath: kind.submission] == Self.uploadID)
        #expect(kind.pendingSubmissionID(of: hike) == nil)
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt != nil })
    }

    /// From there on it is an upload whose notice is missing, and nothing about
    /// it is asked twice.
    @Test("an upload that landed and cannot be queued yet is only queued the next time")
    func noticeAfterALostAnswerIsRetried() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await loseTheAnswer(to: .route, of: hike)
        let transport = StubCommunityTransport()
        transport.queueingScript = [.unreachable]

        let refused = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)
        #expect(refused == .unfinished(.unreachable))
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt != nil })

        let outcome = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)
        #expect(outcome == .submitted)
        #expect(transport.recording.submissionChecks == [Self.uploadID])
        #expect(transport.recording.queueAttempts == [Self.uploadID, Self.uploadID])
    }

    /// The name is on disk before the upload begins, so the next launch has it,
    /// however this one ended.
    @Test("an upload the app was closed over is finished by the next launch", arguments: [
        CommunityUploadKind.route, .photos,
    ])
    func relaunchFinishesTheUpload(_ kind: CommunityUploadKind) async throws {
        let sandbox = try StoreSandbox()
        let hikeID = try await sandbox.withStore { context -> UUID in
            let hike = Fixture.hike(in: context)
            let photo = HikePhoto()
            hike.photos.append(photo)
            _ = await CommunityUploadQueueing.send(
                kind,
                submissionID: Self.uploadID,
                photoIDs: [photo.id],
                of: hike,
                // Nothing written after the upload began reaches the disk.
                save: { if hike[keyPath: kind.submission] == nil { try $0.save() } },
                uploading: { Self.uploadID }
            )
            context.rollback()
            return hike.id
        }

        try await sandbox.withStore { context in
            let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first { $0.id == hikeID })
            #expect(hike[keyPath: kind.submission] == nil)
            #expect(kind.pendingSubmissionID(of: hike) == Self.uploadID)

            let transport = StubCommunityTransport()
            let outcome = await CommunityUploadQueueing.finish(kind, hike: hike, transport: transport)

            #expect(outcome == .submitted)
            #expect(queueAttempts(kind, on: transport) == [Self.uploadID])
            #expect(hike[keyPath: kind.submission] == Self.uploadID)
            #expect(hike.photos.allSatisfy { $0.sentToCommunityAt != nil })
        }
    }

    /// Another device can share the hike, or send a set of its own, while this
    /// one has yet to finish. Its copy is the one the columns speak of, and may
    /// be owed a notice there, and this one still has to be seen by somebody.
    @Test("an upload another device has sent since keeps its name, and this copy is queued too", arguments: [
        CommunityUploadKind.route, .photos,
    ])
    func otherDevicesNameStays(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await loseTheAnswer(to: kind, of: hike)
        hike[keyPath: kind.submission] = "submission-elsewhere"
        hike[keyPath: kind.result] = "result-elsewhere"
        let transport = StubCommunityTransport()

        let outcome = await CommunityUploadQueueing.finish(kind, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        #expect(queueAttempts(kind, on: transport) == [Self.uploadID])
        #expect(hike[keyPath: kind.submission] == "submission-elsewhere")
        #expect(hike[keyPath: kind.result] == "result-elsewhere")
        #expect(kind.pendingSubmissionID(of: hike) == nil)
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt != nil }, "they are in this copy")
    }

    /// Its notice had been saved, and a reviewer has dealt with it since.
    @Test("an upload published beside another device's is not queued again", arguments: [
        CommunityUploadKind.route, .photos,
    ])
    func publishedBesideAnotherIsNotQueued(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await loseTheAnswer(to: kind, of: hike)
        hike[keyPath: kind.submission] = "submission-elsewhere"
        let transport = StubCommunityTransport()
        transport.publicationResult = .success(listing(id: "listing-7", submissionID: Self.uploadID))
        transport.contributionResult = .success("contribution-7")

        let outcome = await CommunityUploadQueueing.finish(kind, hike: hike, transport: transport)

        #expect(outcome == .submitted)
        #expect(queueAttempts(kind, on: transport).isEmpty)
        #expect(hike[keyPath: kind.submission] == "submission-elsewhere")
        #expect(hike[keyPath: kind.result] == nil)
        #expect(kind.pendingSubmissionID(of: hike) == nil)
    }

    /// The columns are in one store and the name in another, and one commit
    /// over both can land in one alone. The first set was published, so a
    /// marker beside its columns would read as stale.
    @Test("the hike names a landed set of photographs before this device lets go of its name")
    func columnsAreSavedBeforeTheNameGoes() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communityPhotoSubmissionID = "photo-submission-1"
        hike.communityPhotoContributionID = "contribution-1"
        _ = await loseTheAnswer(to: .photos, of: hike)
        let transport = StubCommunityTransport()
        transport.queueingScript = [.unreachable]
        var saved: [[String?]] = []

        _ = await CommunityUploadQueueing.finish(.photos, hike: hike, transport: transport) { context in
            saved.append([
                hike.communityPhotoSubmissionID,
                hike.unansweredPhotoUpload?.submissionID,
                hike.unqueuedPhotoSubmissionID,
            ])
            try context.save()
        }

        #expect(saved == [[Self.uploadID, Self.uploadID, nil], [Self.uploadID, nil, Self.uploadID]])
        #expect(hike.communityPhotoContributionID == nil)
        #expect(hike.pendingCommunityPhotoQueueing == Self.uploadID)
    }

    // MARK: It never landed

    @Test("a hike whose upload never landed can be sent again", arguments: [CommunityUploadKind.route, .photos])
    func finishingAnUploadThatNeverLanded(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await loseTheAnswer(to: kind, of: hike)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .success(false)

        let outcome = await CommunityUploadQueueing.finish(
            kind,
            hike: hike,
            transport: transport,
            now: Self.later
        )

        #expect(outcome == .refused(.uploadNeverArrived))
        #expect(queueAttempts(kind, on: transport).isEmpty)
        #expect(hike[keyPath: kind.submission] == nil)
        #expect(hike[keyPath: kind.marker] == nil)
        #expect(hike[keyPath: kind.unanswered] == nil)
        #expect(hike.photos.allSatisfy { $0.sentToCommunityAt == nil })
        #expect(!context.hasChanges)
    }

    /// The first set is public, and its name is what a removal is asked with.
    @Test("a second set of photographs that never landed leaves the first as it was")
    func lostSecondSetKeepsTheFirst() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communityPhotoSubmissionID = "photo-submission-1"
        hike.communityPhotoContributionID = "contribution-1"
        _ = await loseTheAnswer(to: .photos, of: hike)
        #expect(hike.communityPhotoSubmissionID == "photo-submission-1")
        #expect(hike.pendingCommunityPhotoQueueing == Self.uploadID)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .success(false)

        _ = await CommunityUploadQueueing.finish(.photos, hike: hike, transport: transport, now: Self.later)

        #expect(hike.communityPhotoSubmissionID == "photo-submission-1")
        #expect(hike.communityPhotoContributionID == "contribution-1")
        #expect(hike.pendingCommunityPhotoQueueing == nil)
    }

    // MARK: Nobody can say yet

    /// The request can still be on its way, and a hike let go of now would be
    /// sent twice.
    @Test("an upload sent a moment ago is not given up on", arguments: [CommunityUploadKind.route, .photos])
    func freshUploadIsNotGivenUpOn(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await loseTheAnswer(to: kind, of: hike)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .success(false)

        let outcome = await CommunityUploadQueueing.finish(kind, hike: hike, transport: transport)

        #expect(isUnfinished(outcome))
        #expect(kind.pendingSubmissionID(of: hike) == Self.uploadID)
        #expect(queueAttempts(kind, on: transport).isEmpty)
    }

    /// Reached when the form is taken down over a long upload and opened again.
    @Test("an upload still under way is not given up on, however long it takes")
    func uploadUnderWayIsNotGivenUpOn() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .success(false)
        var meanwhile: CommunitySendOutcome?

        let outcome = await CommunityUploadQueueing.send(
            .route,
            submissionID: Self.uploadID,
            photoIDs: [],
            of: hike,
            save: { try $0.save() },
            uploading: {
                meanwhile = await CommunityUploadQueueing.finish(
                    .route,
                    hike: hike,
                    transport: transport,
                    now: Self.later
                )
                return Self.uploadID
            }
        )

        #expect(isUnfinished(try #require(meanwhile)))
        #expect(outcome == .submitted)
        #expect(hike.communitySubmissionID == Self.uploadID)
        #expect(hike.pendingCommunityQueueing == nil)
    }

    /// The question was asked before the upload landed, and what it says is old
    /// by the time it is heard.
    @Test("an upload that is answered while it is being asked after stays sent")
    func answerArrivesDuringTheQuestion() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .success(false)
        let gate = AsyncGate()
        transport.beforeHoldsSubmissionReturns = { await gate.wait() }
        var finishing: Task<CommunitySendOutcome, Never>?

        _ = await CommunityUploadQueueing.send(
            .route,
            submissionID: Self.uploadID,
            photoIDs: [],
            of: hike,
            save: { try $0.save() },
            uploading: {
                finishing = Task {
                    await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport, now: Self.later)
                }
                await settleDelegateHop(until: "the question reaches the transport") {
                    !transport.recording.submissionChecks.isEmpty
                }
                return Self.uploadID
            }
        )
        await gate.open()

        #expect(await finishing?.value == .submitted)
        #expect(hike.communitySubmissionID == Self.uploadID)
        #expect(transport.recording.queueAttempts.isEmpty, "the send had queued it")
    }

    @Test("a question that fails changes nothing", arguments: [CommunityUploadKind.route, .photos])
    func unansweredQuestionChangesNothing(_ kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        _ = await loseTheAnswer(to: kind, of: hike)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .failure(CommunityFailure.unreachable)

        let outcome = await CommunityUploadQueueing.finish(
            kind,
            hike: hike,
            transport: transport,
            now: Self.later
        )

        #expect(outcome == .unfinished(.unreachable))
        #expect(kind.pendingSubmissionID(of: hike) == Self.uploadID)
        #expect(hike[keyPath: kind.submission] == Self.uploadID)
        #expect(queueAttempts(kind, on: transport).isEmpty)
    }
}
