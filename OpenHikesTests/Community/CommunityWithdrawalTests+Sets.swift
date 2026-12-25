//
//  CommunityWithdrawalTests+Sets.swift
//  OpenHikesTests
//
//  A request about photographs sent more than once. The hike's columns name one
//  set, and the others are just as public.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension CommunityWithdrawalTests {
    /// The first set went out of the hike's columns as the second was sent, and
    /// it is still public.
    @Test("a request about photographs names every set, and says which published name is a guess")
    @MainActor
    func everySetIsNamed() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]
        Self.send("set-1", publishedAs: "contribution-1", from: hike)
        Self.send("set-2", publishedAs: "contribution-2", from: hike)

        let photos = try #require(CommunityWithdrawal(contributedPhotosOf: hike))
        let lines = photos.body.components(separatedBy: "\n")

        #expect(photos.submissionID == "set-2")
        #expect(photos.listingID == "contribution-2")
        #expect(photos.subject.contains("contribution-2"))
        #expect(lines.contains("CommunityPhotoContribution: contribution-2"))
        #expect(lines.contains("CommunityPhotoSubmission: set-2"))
        #expect(lines.contains("CommunityPhotoContribution: contribution-set-1 (a guess)"))
        #expect(lines.contains("CommunityPhotoSubmission: set-1"))
        #expect(lines.contains { $0.contains("whose photoSubmission is the submission") })
        #expect(lines.contains { $0.contains("Every set is to go, unless the hiker says otherwise") })
    }

    /// The contribution the hike's column names was published from the set
    /// before the unfinished one.
    @Test("an unfinished set comes first, and the published one before it keeps its record's name")
    @MainActor
    func unfinishedSetComesFirst() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communityPhotoSubmissionID = "set-1"
        hike.communityPhotoContributionID = "contribution-1"
        hike.unansweredPhotoUpload = Self.unanswered("set-2")

        let photos = try #require(CommunityWithdrawal(contributedPhotosOf: hike))
        let lines = photos.body.components(separatedBy: "\n")

        #expect(photos.submissionID == "set-2")
        #expect(!photos.isPublished)
        #expect(lines.contains("CommunityPhotoSubmission: set-2"))
        #expect(lines.contains("CommunityPhotoContribution: contribution-1"))
        #expect(lines.contains("CommunityPhotoSubmission: set-1"))
        #expect(photos.body.contains("the upload never arrived"))
        #expect(!photos.body.contains("awaiting review"), "no reviewer has been told of it")
        #expect(photos.body.contains("asking for them to be taken down"), "one of them is live")
        #expect(!photos.body.contains("There is no"))
    }

    /// *Published* or *waiting* would be true of one set and not of another.
    @Test("the form about several sets says that it is for all of them, and gives no status")
    @MainActor
    func severalSetsHaveNoStatus() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]
        Self.send("set-1", publishedAs: "contribution-1", from: hike)
        #expect(CommunityWithdrawal(contributedPhotosOf: hike)?.statusValue == "Published")

        Self.send("set-2", publishedAs: nil, from: hike)
        let photos = try #require(CommunityWithdrawal(contributedPhotosOf: hike))

        #expect(photos.statusValue == nil)
        #expect(photos.statusFooter == """
        Your request is for every set of photos you sent from this hike. \
        To keep some of them, say which below.
        """)
        #expect(
            photos.body.contains("CommunityPhotoContribution: contribution-set-2 (a guess)"),
            "it can have been published since the app last asked"
        )
    }

    @Test("a request opened before another set was sent names that one too")
    @MainActor
    func aSetSentMeanwhileIsNamed() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]
        Self.send("set-1", publishedAs: "contribution-1", from: hike)
        let opened = try #require(CommunityWithdrawal(contributedPhotosOf: hike))

        Self.send("set-2", publishedAs: nil, from: hike)

        #expect(opened.current(on: hike) == CommunityWithdrawal(contributedPhotosOf: hike))
        #expect(opened.current(on: hike).body.contains("CommunityPhotoSubmission: set-2"))
    }

    /// Reset once the last set turns out to be gone, a hike has nothing in its
    /// columns about the one before.
    @Test("a set is still named, and still offered before a deletion, once the one after it is gone")
    @MainActor
    func theSetBeforeAGoneOneIsNamed() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.photos = [HikePhoto()]
        Self.send("set-1", publishedAs: "contribution-1", from: hike)
        Self.send("set-2", publishedAs: nil, from: hike)
        #expect(CommunityWaitingCheck.forget(.photos, submissionID: "set-2", of: hike))

        let photos = try #require(CommunityWithdrawal(contributedPhotosOf: hike))

        #expect(photos.submissionID == "set-1")
        #expect(photos.statusValue == nil)
        #expect(photos.body.contains("Status: not known to the app"))
        #expect(photos.body.contains("CommunityPhotoContribution: contribution-set-1 (a guess)"))
        #expect(!photos.body.contains("set-2"))
        #expect(HikeDeletionPrompt(hike: hike).removalRequests == [photos])
    }

    /// Lands a set of all the hike's photographs, as `CommunityUploadQueueing`
    /// writes it down.
    @MainActor
    private static func send(_ submissionID: String, publishedAs contributionID: String?, from hike: Hike) {
        CommunityPublisher.markSent(hike.photos.map(\.id), by: submissionID, as: .photos, on: hike, at: .now)
        hike.communityPhotoSubmissionID = submissionID
        hike.communityPhotoContributionID = contributionID
    }
}
