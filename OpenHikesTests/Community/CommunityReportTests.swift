//
//  CommunityReportTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

/// What a reviewer receives when a hiker reports a published hike. The message
/// leaves in somebody else's mail app, so a field missing from it is found only
/// by a reviewer who cannot act. A takedown is a delete, and a delete needs the
/// record names (``CommunityReport``).
@Suite("Community reporting")
struct CommunityReportTests {
    private static func report(
        reason: CommunityReportReason = .objectionable,
        note: String = "",
        listing: CommunityListing = .stub(),
        contribution: CommunityPhotoAttribution? = nil
    ) -> CommunityReport {
        CommunityReport(
            listing: listing,
            reason: reason,
            contribution: contribution,
            note: note
        )
    }

    /// An OpenStreetMap trail, which has no records of its own for a takedown
    /// to name.
    private static func curatedListing(relationID: Int64) -> CommunityListing {
        CommunityListing(
            id: CommunityIdentity.curated(relationID: relationID),
            origin: .openStreetMap(
                relationID: relationID,
                facts: CuratedTrailFacts(tags: ["name": "Soleleitensteig"], route: [])
            ),
            title: "Soleleitensteig",
            authorName: "",
            hikeDate: nil,
            distanceMeters: 6200,
            photoCount: 0,
            latitude: 47.6,
            longitude: 12.8,
            publishedAt: Date(timeIntervalSince1970: 1_750_000_000)
        )
    }

    private static let contribution = CommunityPhotoAttribution(
        contributionID: "contribution-9",
        photoSubmissionID: "photo-submission-9",
        credit: "Cass",
        authorID: "author-cass"
    )

    // MARK: - What the reviewer can act on

    @Test("the report names both records a takedown has to delete")
    func reportCarriesBothRecordNames() {
        let report = Self.report(
            listing: .stub(id: "listing-42", submissionID: "submission-42")
        )

        #expect(report.body.contains("CommunityHike: listing-42"))
        #expect(report.body.contains("CommunityHikeSubmission: submission-42"))
        #expect(report.body.hasSuffix("""
        Deleting the CommunityHike record unlists the hike; deleting the
        CommunityHikeSubmission record removes the route and photographs behind it.
        """))
    }

    @Test("the subject identifies the listing without being opened")
    func subjectIdentifiesTheListing() {
        #expect(Self.report(listing: .stub(id: "listing-42")).subject.contains("listing-42"))
    }

    @Test("the report says what it was reported for")
    func reportNamesTheReason() {
        let report = Self.report(reason: .privacy)

        #expect(report.body.contains(CommunityReportReason.privacy.reportedDescription))
    }

    @Test("what the hiker typed reaches the reviewer")
    func noteReachesTheReviewer() {
        let report = Self.report(reason: .other, note: "The third photo shows a house number")

        #expect(report.body.contains("The third photo shows a house number"))
    }

    /// An empty *From the reporter* reads as a complaint nobody wrote.
    @Test("a blank note leaves no empty heading behind")
    func blankNoteIsOmitted() {
        #expect(!Self.report(note: "   \n  ").body.contains("From the reporter"))
    }

    /// A hike may be shared without a name.
    @Test("an unnamed author is said rather than left blank")
    func unnamedAuthorIsStated() {
        let report = Self.report(listing: .stub(authorName: ""))

        #expect(report.body.contains("Shared by: (no name given)"))
    }

    // MARK: - The mailto:

    /// The note needs escaping, or a mail put together without it would be the
    /// same.
    @Test("the report's mail carries its own subject and body")
    func mailIsTheReports() {
        let report = Self.report(note: "Photo 2 & photo 3 = the same house")

        #expect(report.mailURL == CommunityReport.mailURL(subject: report.subject, body: report.body))
    }

    /// ``CommunityWithdrawal`` goes out through the same function.
    @Test("a composed mail goes to the published address, with its subject and its body")
    func mailIsAddressedToTheReviewer() throws {
        let url = try #require(CommunityReport.mailURL(subject: "subject-1", body: "body-1"))

        #expect(url.absoluteString == "mailto:\(CommunityReport.recipient)?subject=subject-1&body=body-1")
    }

    /// Why the URL is built by hand: `URLComponents` leaves `&` and `=` alone
    /// in a query, and a note with either would end the body there.
    @Test("a note containing & or = does not truncate the body")
    func queryDelimitersInTheNoteAreEscaped() throws {
        let note = "Photo 2 & photo 3 = the same house"
        let url = try #require(CommunityReport.mailURL(subject: "subject-1", body: note))

        #expect(url.absoluteString.contains("%26"))
        #expect(url.absoluteString.contains("%3D"))
        #expect(try Self.query(of: url).contains(note))
    }

    /// Several mail clients still decode `+` in a query as a space.
    @Test("a plus sign survives the trip")
    func plusSignIsEscaped() throws {
        let url = try #require(CommunityReport.mailURL(subject: "subject-1", body: "3+ hours out"))

        #expect(url.absoluteString.contains("%2B"))
        #expect(!url.absoluteString.contains("3+ hours"))
    }

    /// A title is somebody else's typing. With no URL, the hiker would be left
    /// to copy the message out by hand.
    @Test("an awkward title still composes a mail, and arrives whole")
    func awkwardTitleStillComposes() throws {
        let title = "Ridge #4 — 100% up & over?"
        let url = try #require(CommunityReport.mailURL(subject: "subject-1", body: title))

        #expect(try Self.query(of: url).hasSuffix("&body=\(title)"))
    }

    /// Through `URLComponents`: below iOS 26, `URL` keeps no query for an
    /// opaque URL such as a `mailto:`.
    private static func query(of url: URL) throws -> String {
        try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.query)
    }

    // MARK: - The fallback

    @Test("the copyable fallback carries the address and the record names")
    func fallbackCarriesEverything() {
        let text = Self.report(listing: .stub(id: "listing-42")).plainText

        #expect(text.contains(CommunityReport.recipient))
        #expect(text.contains("listing-42"))
    }

    // MARK: - The reasons

    /// The hiker reads the title in a list, and the reviewer the description
    /// alone in a mailbox.
    @Test("every reason is worded for both readers", arguments: CommunityReportReason.allCases)
    func everyReasonIsWorded(reason: CommunityReportReason) {
        #expect(!reason.title.isEmpty)
        #expect(!reason.reportedDescription.isEmpty)
        #expect(Self.report(reason: reason).mailURL != nil)
    }

    /// The picker draws `pickerOrder` and not `allCases`, so a reason missing
    /// from it could never be chosen.
    @Test("the picker offers every reason, with Something Else last")
    func pickerOrderCoversEveryReason() {
        #expect(Set(CommunityReportReason.pickerOrder) == Set(CommunityReportReason.allCases))
        #expect(CommunityReportReason.pickerOrder.count == CommunityReportReason.allCases.count)
        #expect(CommunityReportReason.pickerOrder.last == .other)
    }

    // MARK: - Reporting one photograph rather than a hike

    /// The photograph is somebody else's, on a third party's trail. Naming the
    /// hike's two records would ask a reviewer to take down a trail nobody
    /// complained about.
    @Test("a photo report names the contribution's two records")
    func photoReportNamesTheContribution() {
        let body = Self.report(
            listing: .stub(id: "listing-42", submissionID: "submission-42"),
            contribution: Self.contribution
        ).body

        #expect(body.contains("\(CommunitySchema.contributionType): contribution-9"))
        #expect(body.contains("\(CommunitySchema.photoSubmissionType): photo-submission-9"))
        #expect(!body.contains("\(CommunitySchema.listingType): listing-42"))
        #expect(!body.contains("\(CommunitySchema.submissionType): submission-42"))
        #expect(body.contains("not part of this report"))
    }

    @Test("a photo report still says which hike and who added it")
    func photoReportNamesTheContextAndTheAuthor() {
        let body = Self.report(
            listing: .stub(id: "listing-42", title: "Almbachklamm"),
            contribution: Self.contribution
        ).body

        #expect(body.contains("Almbachklamm"))
        #expect(body.contains("Cass"))
        #expect(body.contains("A photo somebody added"))
    }

    /// The contribution's two names are all a takedown needs, also where the
    /// trail has no records of its own. Its title and date come last.
    @Test("a photo report on an OpenStreetMap trail names records, not an upstream link")
    func photoReportOnACuratedTrail() {
        let body = Self.report(
            listing: Self.curatedListing(relationID: 12_345),
            contribution: Self.contribution
        ).body

        #expect(body.contains("contribution-9"))
        #expect(!body.contains("openstreetmap.org"))
        #expect(body.hasSuffix("Published: 2025-06-15"))
    }

    @Test("the subject names the contribution rather than the hike")
    func photoReportSubject() {
        let report = Self.report(
            listing: .stub(id: "listing-42"),
            contribution: Self.contribution
        )
        #expect(report.subject.contains("contribution-9"))
        #expect(!report.subject.contains("listing-42"))
    }
}
