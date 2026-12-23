//
//  CommunityWaitingCheckTests.swift
//  OpenHikesTests
//
//  What *Check Whether It's Still Waiting* may conclude, about a hike and
//  about contributed photographs alike, and what *Reset* then forgets.
//

import CloudKit
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community waiting check")
struct CommunityWaitingCheckTests {
    nonisolated private static let kinds: [CommunityUploadKind] = [.route, .photos]

    private static func waitingHike(_ kind: CommunityUploadKind, in context: ModelContext) -> Hike {
        let hike = Fixture.hike(in: context)
        hike[keyPath: kind.submission] = "sub-1"
        return hike
    }

    private static func publish(_ kind: CommunityUploadKind, through transport: StubCommunityTransport) {
        switch kind {
        case .route:
            transport.publicationResult = .success(CommunityListing(
                id: "result-1",
                submissionID: "sub-1",
                title: "Pilis Ridge",
                authorName: "Anna",
                authorID: "author-1",
                hikeDate: .now,
                distanceMeters: 1000,
                photoCount: 0,
                latitude: 47.7,
                longitude: 18.9,
                publishedAt: .now
            ))
        case .photos:
            transport.contributionResult = .success("result-1")
        }
    }

    // MARK: The three answers

    @Test("a submission that is still there is still waiting", arguments: kinds)
    func stillWaiting(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(kind, in: context)
        let transport = StubCommunityTransport()

        let standing = try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport)

        #expect(standing == .waiting)
        #expect(transport.recording.submissionChecks == ["sub-1"])
        #expect(hike[keyPath: kind.submission] == "sub-1")
        #expect(hike[keyPath: kind.result] == nil)
    }

    /// The submission is not asked after: one that a listing names is live,
    /// whatever became of it, and must never be offered *Reset*.
    @Test("a published record is the answer, and is remembered", arguments: kinds)
    func published(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(kind, in: context)
        let transport = StubCommunityTransport()
        Self.publish(kind, through: transport)
        transport.holdsSubmissionResult = .success(false)

        let standing = try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport)

        #expect(standing == .published)
        #expect(hike[keyPath: kind.result] == "result-1")
        #expect(transport.recording.submissionChecks.isEmpty)
    }

    @Test("a submission that is gone is told, and nothing is cleared by asking", arguments: kinds)
    func gone(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(kind, in: context)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .success(false)

        let standing = try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport)

        #expect(standing == .gone(submissionID: "sub-1"))
        #expect(hike[keyPath: kind.submission] == "sub-1", "the hiker confirms before anything moves")
    }

    // MARK: Failures

    /// `noLongerAvailable` among them: thrown, it is an error about the whole
    /// request and not the server's word on this record.
    @Test(
        "a failed question about the submission throws and clears nothing",
        arguments: kinds,
        [
            CommunityFailure.unreachable, .notPermitted, .notSignedIn, .noLongerAvailable, .unavailable("partial"),
        ]
    )
    func failedSubmissionRead(kind: CommunityUploadKind, failure: CommunityFailure) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(kind, in: context)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .failure(failure)

        await #expect(throws: failure) {
            try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport)
        }
        #expect(hike[keyPath: kind.submission] == "sub-1")
    }

    @Test("a cancelled question throws and clears nothing", arguments: kinds)
    func cancelledRead(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(kind, in: context)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .failure(CancellationError())

        await #expect(throws: CancellationError.self) {
            try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport)
        }
        #expect(hike[keyPath: kind.submission] == "sub-1")
    }

    /// With the submission gone, going on to ask about it would offer *Reset*
    /// for a hike that may well be published.
    @Test("a failed question about the published record is not taken for none", arguments: kinds)
    func failedPublicationRead(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(kind, in: context)
        let transport = StubCommunityTransport()
        transport.publicationResult = .failure(.unreachable)
        transport.contributionResult = .failure(.unreachable)
        transport.holdsSubmissionResult = .success(false)

        await #expect(throws: CommunityFailure.unreachable) {
            try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport)
        }
        #expect(transport.recording.submissionChecks.isEmpty)
    }

    // MARK: A hike that moved on

    @Test("a hike that is not waiting asks nothing", arguments: kinds)
    func notWaiting(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let never = Fixture.hike(in: context)
        let live = Self.waitingHike(kind, in: context)
        live[keyPath: kind.result] = "result-1"
        let transport = StubCommunityTransport()

        for hike in [never, live] {
            let standing = try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport)
            #expect(standing == .notWaiting)
        }
        #expect(transport.recording.publicationChecks.isEmpty)
        #expect(transport.recording.contributionChecks.isEmpty)
        #expect(transport.recording.submissionChecks.isEmpty)
    }

    @Test("an answer about an upload that was sent again is dropped", arguments: kinds)
    func sentAgainMeanwhile(kind: CommunityUploadKind) async throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(kind, in: context)
        let transport = StubCommunityTransport()
        transport.holdsSubmissionResult = .success(false)
        let gate = AsyncGate()
        transport.beforeHoldsSubmissionReturns = { await gate.wait() }

        let check = Task {
            try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport)
        }
        await settleDelegateHop(until: "the check reaches the transport") {
            transport.recording.submissionChecks == ["sub-1"]
        }
        hike[keyPath: kind.submission] = "sub-2"
        await gate.open()

        #expect(try await check.value == .notWaiting)
        #expect(hike[keyPath: kind.submission] == "sub-2")
    }

    // MARK: Resetting

    @Test("a reset forgets one upload, its marker with it, and leaves the other", arguments: kinds)
    func forgetsOne(kind: CommunityUploadKind) throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(kind, in: context)
        hike[keyPath: kind.marker] = "sub-1"
        let other: CommunityUploadKind = kind == .route ? .photos : .route
        hike[keyPath: other.submission] = "other-1"
        hike[keyPath: other.result] = "other-result-1"

        #expect(CommunityWaitingCheck.forget(kind, submissionID: "sub-1", of: hike))

        #expect(hike[keyPath: kind.submission] == nil)
        #expect(hike[keyPath: kind.marker] == nil)
        #expect(CommunityUploadKind.unfinished(of: hike) == nil)
        #expect(hike[keyPath: other.submission] == "other-1")
        #expect(hike[keyPath: other.result] == "other-result-1")
    }

    /// The alert can stand open while another device's change arrives.
    @Test("a reset never touches an upload that was published or sent again since", arguments: kinds)
    func forgetsOnlyWhatWasAsked(kind: CommunityUploadKind) throws {
        let context = try Fixture.modelContext()
        let published = Self.waitingHike(kind, in: context)
        published[keyPath: kind.result] = "result-1"
        let resent = Self.waitingHike(kind, in: context)
        resent[keyPath: kind.submission] = "sub-2"

        #expect(!CommunityWaitingCheck.forget(kind, submissionID: "sub-1", of: published))
        #expect(!CommunityWaitingCheck.forget(kind, submissionID: "sub-1", of: resent))

        #expect(published[keyPath: kind.submission] == "sub-1")
        #expect(published[keyPath: kind.result] == "result-1")
        #expect(resent[keyPath: kind.submission] == "sub-2")
    }

    @Test("a refused reset leaves the upload waiting, now and after the next save", arguments: kinds)
    func refusedReset(kind: CommunityUploadKind) throws {
        let container = try Fixture.modelContainer()
        let context = ModelContext(container)
        let hike = Self.waitingHike(kind, in: context)
        try context.save()

        let reset = CommunityWaitingCheck.forget(kind, submissionID: "sub-1", of: hike) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
        #expect(!reset)
        #expect(kind.isWaiting(for: "sub-1", on: hike))

        try context.save()
        let reloaded = try #require(ModelContext(container).fetch(FetchDescriptor<Hike>()).first)
        #expect(reloaded[keyPath: kind.submission] == "sub-1")
    }

    @Test("a published hike offers photographs again once the declined ones are reset")
    func photosAreOfferedAgain() throws {
        let context = try Fixture.modelContext()
        let hike = Self.waitingHike(.photos, in: context)

        #expect(CommunityWaitingCheck.forget(.photos, submissionID: "sub-1", of: hike))

        let contribution = CommunityContributionState(
            submissionID: hike.communityPhotoSubmissionID,
            contributionID: hike.communityPhotoContributionID
        )
        #expect(contribution == .notShared, "the published menu hides Add Photos only while a set is waiting")
    }

    // MARK: What is said

    @Test("no answer is ever called a rejection, and only a gone record offers Reset")
    func answers() {
        let answers: [CommunityLivenessAnswer] = [
            .failed, .live, .takenDown,
            .waiting(.route), .waiting(.photos),
            .published(.route), .published(.photos),
            .gone(.route, submissionID: "sub-1"), .gone(.photos, submissionID: "sub-1"),
        ]
        for answer in answers {
            for text in [answer.title, answer.message] {
                #expect(!text.isEmpty)
                #expect(!text.lowercased().contains("reject"))
                #expect(!text.lowercased().contains("declin"))
            }
        }
        #expect(answers.filter(\.offersReset) == [
            .takenDown, .gone(.route, submissionID: "sub-1"), .gone(.photos, submissionID: "sub-1"),
        ])
    }
}
