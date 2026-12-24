//
//  CommunityWithdrawalTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// What a reviewer receives when a hiker asks for their own hike back. The
/// message leaves in somebody else's mail app, so a field missing from it is
/// found only by a reviewer who cannot act. The record names are on the `Hike`
/// row and nowhere else, so this is the last moment they can be read.
@Suite("Community withdrawal")
struct CommunityWithdrawalTests {
    private static let walked = Date(timeIntervalSince1970: 1_700_000_000)

    private static func withdrawal(
        submissionID: String = "submission-42",
        listingID: String? = "listing-42",
        title: String = "Ben Nevis",
        kind: CommunityWithdrawal.Subject = .hike,
        note: String = ""
    ) -> CommunityWithdrawal {
        CommunityWithdrawal(
            submissionID: submissionID,
            listingID: listingID,
            title: title,
            hikeDate: walked,
            kind: kind,
            note: note
        )
    }

    // MARK: - What the reviewer can act on

    /// The privacy policy and the terms ask for enough detail to identify the
    /// hike, and only these two names are ever enough.
    @Test("a published hike's request names both records")
    func publishedNamesBothRecords() {
        let body = Self.withdrawal().body

        #expect(body.contains("CommunityHike: listing-42"))
        #expect(body.contains("CommunityHikeSubmission: submission-42"))
    }

    @Test("a submission still in the queue names only the submission")
    func awaitingReviewNamesOnlyTheSubmission() {
        let body = Self.withdrawal(listingID: nil).body

        #expect(body.contains("CommunityHikeSubmission: submission-42"))
        #expect(!body.contains("CommunityHike: "))
        #expect(body.contains("no CommunityHike record yet"))
    }

    /// A reviewer deletes two records for a published hike, and one for a
    /// waiting one.
    @Test("the request says which state the hike is in", arguments: [
        ("listing-42", "published"),
        (nil, "awaiting review"),
    ])
    func statusIsStated(listingID: String?, expected: String) {
        #expect(Self.withdrawal(listingID: listingID).body.contains("Status: \(expected)"))
    }

    @Test("the subject identifies the hike without being opened", arguments: [
        ("listing-42", "listing-42"),
        (nil, "submission-42"),
    ])
    func subjectIdentifiesTheHike(listingID: String?, expected: String) {
        #expect(Self.withdrawal(listingID: listingID).subject.contains(expected))
    }

    @Test("the request carries the title and the date walked")
    func carriesTitleAndDate() {
        let body = Self.withdrawal(title: "Ben Nevis").body

        #expect(body.contains("Title: Ben Nevis"))
        #expect(body.contains("2023-11-14"))
    }

    @Test("what the hiker typed reaches the reviewer")
    func noteReachesTheReviewer() {
        let body = Self.withdrawal(note: "My daughter is in two of the photos").body

        #expect(body.contains("My daughter is in two of the photos"))
    }

    @Test("a blank note leaves no empty heading behind")
    func blankNoteIsOmitted() {
        #expect(!Self.withdrawal(note: "  \n ").body.contains("From the hiker"))
    }

    /// The app cannot delete a public record, so *asked* is kept apart from
    /// *happened*.
    @Test("nothing claims the hike has been taken down")
    func claimsNothing() {
        let body = Self.withdrawal().body.lowercased()

        #expect(body.contains("asking"))
        #expect(!body.contains("has been removed"))
        #expect(!body.contains("was taken down"))
    }

    // MARK: - The mailto:

    @Test("the composed mail goes to the published address")
    func mailIsAddressedToTheReviewer() throws {
        let url = try #require(Self.withdrawal().mailURL)

        #expect(url.scheme == "mailto")
        #expect(url.absoluteString.hasPrefix("mailto:\(CommunityReport.recipient)?"))
    }

    /// ``CommunityReport`` escapes for both. Left alone, `&` or `=` would end
    /// the body early.
    @Test("a note containing & or = does not truncate the body")
    func queryDelimitersInTheNoteAreEscaped() throws {
        let note = "Photo 2 & photo 3 = my front door"
        let url = try #require(Self.withdrawal(note: note).mailURL)
        // Through `URLComponents`: below iOS 26, `URL` keeps no query for an
        // opaque URL such as a `mailto:`.
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.query)

        #expect(url.absoluteString.contains("%26"))
        #expect(query.contains(note))
    }

    /// With no URL, the hiker would be left to copy the request out by hand.
    @Test("an awkward title still composes a mail")
    func awkwardTitleStillComposes() throws {
        let url = try #require(
            Self.withdrawal(title: "Ridge #4 — 100% up & over?").mailURL
        )

        #expect(url.scheme == "mailto")
    }

    // MARK: - The fallback

    @Test("the copyable fallback carries the address and the record names")
    func fallbackCarriesEverything() {
        let text = Self.withdrawal().plainText

        #expect(text.contains(CommunityReport.recipient))
        #expect(text.contains("listing-42"))
        #expect(text.contains("submission-42"))
    }

    // MARK: - The other thing a hiker can publish

    /// Naming the hike's two records would ask a reviewer to take down a trail
    /// nobody asked about.
    @Test("a photo withdrawal names the contribution's records and not a hike's")
    func photoWithdrawalNamesItsOwnRecords() {
        let body = Self.withdrawal(
            submissionID: "photo-submission-9",
            listingID: "contribution-9",
            kind: .photographs
        ).body

        #expect(body.contains("\(CommunitySchema.contributionType): contribution-9"))
        #expect(body.contains("\(CommunitySchema.photoSubmissionType): photo-submission-9"))
        #expect(!body.contains(CommunitySchema.listingType))
        #expect(!body.contains(CommunitySchema.submissionType))
    }

    @Test("a photo withdrawal says the trail is not part of the request")
    func photoWithdrawalSpareTheTrail() {
        let published = Self.withdrawal(kind: .photographs).body
        #expect(published.contains("The trail itself is not part of this request."))
        // A hiker can add photographs to a hike they published themselves.
        #expect(!published.contains("somebody else"))

        // Nothing is published yet, so it is *withdraw* and not *take down*.
        let waiting = Self.withdrawal(listingID: nil, kind: .photographs).body
        #expect(waiting.contains("withdraw"))
        #expect(waiting.contains("There is no \(CommunitySchema.contributionType) record yet"))
    }

    @Test("a hike that contributed nothing has nothing to withdraw")
    @MainActor
    func nothingContributedIsNothingToAskAbout() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        #expect(CommunityWithdrawal(contributedPhotosOf: hike) == nil)

        hike.communityPhotoSubmissionID = "photo-submission-9"
        let waiting = try #require(CommunityWithdrawal(contributedPhotosOf: hike))
        #expect(waiting.kind == .photographs)
        #expect(waiting.isAboutPhotographs)
        #expect(!waiting.isPublished)

        hike.communityPhotoContributionID = "contribution-9"
        let live = try #require(CommunityWithdrawal(contributedPhotosOf: hike))
        #expect(live.isPublished)
        #expect(live.subject.contains("contribution-9"))
    }

    @Test("the two withdrawals a hike can make are about different records")
    @MainActor
    func theTwoWithdrawalsStayApart() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        hike.communityListingID = "listing-1"
        hike.communityPhotoSubmissionID = "photo-submission-9"
        hike.communityPhotoContributionID = "contribution-9"

        let own = try #require(CommunityWithdrawal(hike: hike))
        let photos = try #require(CommunityWithdrawal(contributedPhotosOf: hike))

        #expect(own.submissionID == "submission-1")
        #expect(own.listingID == "listing-1")
        #expect(photos.submissionID == "photo-submission-9")
        #expect(photos.listingID == "contribution-9")
    }

    /// The marker is in the device-local store and the column in the mirrored
    /// one, and one commit can land without the other. The upload is on the
    /// server all the same, and the menu offers to ask for it back.
    @Test("an upload only the queueing marker remembers can still be withdrawn")
    @MainActor
    func markerAloneIsEnoughToWithdraw() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.unqueuedSubmissionID = "submission-7"
        hike.unqueuedPhotoSubmissionID = "photo-submission-7"

        let own = try #require(CommunityWithdrawal(hike: hike))
        let photos = try #require(CommunityWithdrawal(contributedPhotosOf: hike))

        #expect(own.submissionID == "submission-7")
        #expect(!own.isPublished)
        #expect(photos.submissionID == "photo-submission-7")
        #expect(!photos.isPublished)
    }

    /// The screen speaks of the set that did not finish, and the contribution
    /// was published from the one before it.
    @Test("an unfinished upload is the one asked back, and is not called published")
    @MainActor
    func unfinishedUploadIsNamedFirst() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communityPhotoSubmissionID = "photo-submission-1"
        hike.communityPhotoContributionID = "contribution-1"
        hike.unansweredPhotoUpload = UnansweredCommunityUpload(
            submissionID: "photo-submission-2",
            photoIDs: [],
            lastSentAt: .now
        )

        let photos = try #require(CommunityWithdrawal(contributedPhotosOf: hike))

        #expect(photos.submissionID == "photo-submission-2")
        #expect(!photos.isPublished)
        #expect(photos.statusValue == "Not yet sent for review")
        #expect(!photos.body.contains("awaiting review"), "no reviewer has been told of it")
        #expect(photos.body.contains("the upload never arrived"))
    }

    /// The delete question is up for as long as the hiker reads it, and the
    /// check that finds the listing can answer in between.
    @Test("a request asked again names the listing found since")
    @MainActor
    func currentRequestNamesTheListingFoundSince() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        hike.communityPhotoSubmissionID = "photo-submission-9"
        let own = try #require(CommunityWithdrawal(hike: hike))
        let photos = try #require(CommunityWithdrawal(contributedPhotosOf: hike))

        hike.communityListingID = "listing-1"
        hike.communityPhotoContributionID = "contribution-9"

        #expect(own.current(on: hike).listingID == "listing-1")
        #expect(photos.current(on: hike).listingID == "contribution-9")
    }

    /// Reset, sent again or deleted, on this device or another. The names in the
    /// request may be the last there are.
    @Test("a request stays as it was once the hike no longer has the upload")
    @MainActor
    func currentRequestOutlivesTheUploadOnTheHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.communitySubmissionID = "submission-1"
        hike.communityListingID = "listing-1"
        let request = try #require(CommunityWithdrawal(hike: hike))

        hike.communitySubmissionID = "submission-2"
        hike.communityListingID = nil
        #expect(request.current(on: hike) == request)

        hike.communitySubmissionID = nil
        #expect(request.current(on: hike) == request)

        context.delete(hike)
        try context.save()
        #expect(request.current(on: hike) == request)
    }

    // MARK: - What the form says

    @Test("the form about a hike asks about the hike", arguments: [
        ("listing-42", "Published", "Other hikers can find this hike now."),
        (nil, "Waiting for review", "This was sent and has not been published yet."),
    ])
    func hikeFormAsksAboutTheHike(listingID: String?, status: String, footer: String) {
        let request = Self.withdrawal(listingID: listingID)

        #expect(request.formTitle == "Ask for Removal")
        #expect(request.titleLabel == "Hike")
        #expect(request.statusValue == status)
        #expect(request.statusFooter == footer)
        #expect(request.noteFooter == "You don’t have to give a reason. It’s your hike.")
        #expect(request.handoffFooter == """
        Your request opens in your mail app. Deleting this hike doesn’t take the shared copy down.
        """)
    }

    /// Many who send photographs never published the hike, so the form must not
    /// call it theirs.
    @Test("the form about photographs asks about the photographs", arguments: [
        ("contribution-9", "Published", "Other hikers can see these photos now."),
        (nil, "Waiting for review", "These photos were sent and have not been published yet."),
    ])
    func photoFormAsksAboutThePhotographs(listingID: String?, status: String, footer: String) {
        let request = Self.withdrawal(listingID: listingID, kind: .photographs)

        #expect(request.formTitle == "Ask for Photo Removal")
        #expect(request.titleLabel == "Photos from")
        #expect(request.statusValue == status)
        #expect(request.statusFooter == footer)
        #expect(request.noteFooter == "You don’t have to give a reason. They’re your photos.")
        #expect(request.handoffFooter == """
        Your request opens in your mail app. Deleting this hike doesn’t take the shared photos down.
        """)
    }
}
