//
//  CommunityReport.swift
//  OpenHikes
//
//  What a hiker says about somebody else's published hike, and the mail it
//  turns into.
//
//  **Mail and not a record**, because the public database accepts a write only
//  from a signed-in account, and browsing needs none: a report has to be open
//  to every hiker who can see the hike. An inbox is also where a person looks,
//  and Guideline 1.2 asks for action within 24 hours.
//
//  **Opened in a mail app is not sent.** The app cannot watch the message
//  leave, so nothing here says that a report was sent.
//
//  **The record names are in the body**, because a takedown is a reviewer's
//  delete and a delete needs a record ID: the listing's to unlist the hike, the
//  submission's to remove its content.
//

import Foundation

/// Why a hiker is reporting a published hike, in words for what they can see on
/// the screen.
nonisolated enum CommunityReportReason: String, CaseIterable, Identifiable, Sendable {
    /// A route that would put somebody in danger, or is not the trail it says
    /// it is.
    case misleading = "misleading"
    /// Somebody else's route or photographs, published as this hiker's own.
    case notTheirs = "notTheirs"
    /// The pictures, the title or the description.
    case objectionable = "objectionable"
    case other = "other"
    /// A trail that starts at somebody's door, or a photograph of a person who
    /// did not agree to be in it.
    case privacy = "privacy"

    /// The order the picker draws them in: the commonest first and ``other``
    /// last. Apart from the order they are declared in, which SwiftLint's
    /// `sorted_enum_cases` holds to the alphabet.
    static let pickerOrder: [Self] = [.objectionable, .privacy, .notTheirs, .misleading, .other]

    var id: String { rawValue }

    /// What the picker shows.
    var title: String {
        switch self {
        case .objectionable: String(localized: "Offensive or inappropriate")
        case .privacy: String(localized: "Private place or person")
        case .notTheirs: String(localized: "Published without permission")
        case .misleading: String(localized: "Dangerous or misleading route")
        case .other: String(localized: "Something else")
        }
    }

    /// What the mail says. Not the picker's words: a reviewer reads this out of
    /// context, so it names the subject too.
    var reportedDescription: String {
        switch self {
        case .objectionable: "Offensive or inappropriate content"
        case .privacy: "Reveals a private place or an identifiable person"
        case .notTheirs: "Published without the owner’s permission"
        case .misleading: "Dangerous or misleading route"
        case .other: "Something else"
        }
    }
}

/// One hiker's report of one published hike, and the mail it composes. A value,
/// so that a suite can assert what a reviewer receives.
nonisolated struct CommunityReport: Equatable, Sendable {
    /// Where reports go: the address the privacy policy publishes, so that
    /// there is one inbox to keep the 24 hours in.
    static let recipient = "zsombor.rajki@gmail.com"

    var listing: CommunityListing
    /// The contributed set this is about, or `nil` for a report about the hike.
    ///
    /// It also decides which records the reviewer is told to leave alone: a
    /// report about a photograph must never read as a request to delete the
    /// trail it is on.
    var contribution: CommunityPhotoAttribution?
    var reason: CommunityReportReason
    /// What the hiker typed, or empty. Trimmed on the way in by
    /// ``init(listing:reason:contribution:note:)``.
    var note: String

    init(
        listing: CommunityListing,
        reason: CommunityReportReason,
        contribution: CommunityPhotoAttribution? = nil,
        note: String = ""
    ) {
        self.listing = listing
        self.contribution = contribution
        self.reason = reason
        self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Carries the name of the record the report is about, so that two reports
    /// can be told apart in a mailbox.
    var subject: String {
        contribution.map { "OpenHikes photo report: \($0.contributionID)" }
            ?? "OpenHikes report: \(listing.id)"
    }

    /// Everything the reviewer needs to find the hike, judge the complaint and
    /// delete the right records.
    ///
    /// Not localized: one person reads these, in one language.
    var body: String {
        var lines = [
            contribution == nil
                ? "A hike published in OpenHikes has been reported."
                : "A photo somebody added to a hike in OpenHikes has been reported.",
            "",
            "Reported for: \(reason.reportedDescription)",
        ]
        if !note.isEmpty {
            lines.append(contentsOf: ["", "From the reporter:", note])
        }
        if let contribution {
            // On their own and first. The hike follows as context.
            lines.append(contentsOf: [
                "",
                "The photos",
                "Added by: \(contribution.credit ?? "(no name given)")",
                "",
                "Records to review",
                "\(CommunitySchema.contributionType): \(contribution.contributionID)",
                "\(CommunitySchema.photoSubmissionType): \(contribution.photoSubmissionID)",
                "",
                "Deleting the \(CommunitySchema.contributionType) record takes the photos off",
                "the hike; deleting the \(CommunitySchema.photoSubmissionType) record removes",
                "the photos themselves.",
                "The hike below is somebody else’s and is not part of this report.",
            ])
        }
        lines.append(contentsOf: [
            "",
            contribution == nil ? "The hike" : "The hike they were added to",
            "Title: \(listing.title)",
            "Shared by: \(listing.authorName.isEmpty ? "(no name given)" : listing.authorName)",
            "Hiked: \(listing.hikeDate.map(Self.reviewerDate.string(from:)) ?? "(not recorded)")",
            "Published: \(Self.reviewerDate.string(from: listing.publishedAt))",
        ])
        // A contribution has named its own two records above, and the hike's
        // are left out on purpose, because it is not to be deleted.
        //
        // ``CommunityHikeView`` offers no report on a curated route, which has
        // no record and no author. The guard is for one that arrives anyway.
        if contribution != nil { return lines.joined(separator: "\n") }
        guard let submissionID = listing.submissionID else {
            // Read off the origin and not cut out of the id, which would give a
            // wrong relation without a sign if the prefix changed.
            let upstream = listing.relationID
                .map { "https://www.openstreetmap.org/relation/\($0)" }
                ?? "(this listing names no OpenStreetMap relation: \(listing.id))"
            lines.append(contentsOf: [
                "",
                "This hike came from OpenStreetMap and was not published by anyone.",
                "There is no record to remove. Corrections belong upstream, at",
                upstream,
            ])
            return lines.joined(separator: "\n")
        }
        lines.append(contentsOf: [
            "",
            "Records to review",
            "\(CommunitySchema.listingType): \(listing.id)",
            "\(CommunitySchema.submissionType): \(submissionID)",
            "",
            "Deleting the \(CommunitySchema.listingType) record unlists the hike; deleting the",
            "\(CommunitySchema.submissionType) record removes the route and photographs behind it.",
        ])
        return lines.joined(separator: "\n")
    }

    /// The `mailto:` this opens, or `nil` if it could not be formed.
    var mailURL: URL? {
        Self.mailURL(subject: subject, body: body)
    }

    /// One composed message as a `mailto:` to ``recipient``, or `nil` if it
    /// could not be formed. ``CommunityWithdrawal`` uses it too.
    ///
    /// Escaped by hand, because `URLComponents.queryItems` leaves `&` and `=`
    /// alone, and a note with either would end the body early.
    static func mailURL(subject: String, body: String) -> URL? {
        guard let escapedSubject = escape(subject),
              let escapedBody = escape(body)
        else { return nil }
        return URL(string: "mailto:\(recipient)?subject=\(escapedSubject)&body=\(escapedBody)")
    }

    /// The whole message as one block, to copy when there is no mail app.
    var plainText: String {
        Self.plainText(subject: subject, body: body)
    }

    /// One composed message as the block a hiker copies, recipient included.
    static func plainText(subject: String, body: String) -> String {
        "To: \(recipient)\nSubject: \(subject)\n\n\(body)"
    }

    /// Fixed and not the hiker's locale, so that the dates in one inbox can be
    /// compared.
    static let reviewerDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Percent-encodes one `mailto:` parameter: `.urlQueryAllowed` without the
    /// characters that mean something in a query, and without `+`, which some
    /// mail clients decode as a space.
    private static func escape(_ value: String) -> String? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed)
    }
}
