//
//  CommunityWithdrawal.swift
//  OpenHikes
//
//  What a hiker says to have something they published taken down, and the mail
//  it turns into: *Ask for Removal*, which the *Removal* paragraphs of the
//  privacy policy and the terms on openhikes.app promise.
//
//  Mail, with the record names in the body, for the reasons in
//  ``CommunityReport``, and nothing here says that a takedown has happened. The
//  names live only on the `Hike` row, so deleting the hike destroys what
//  identifies the upload to a reviewer.
//
//  - **The listing is optional**, because a hike has a submission from the
//    moment it is sent and a listing only once it is published. The message
//    says which.
//  - **For photographs, the trail is never named as a record to remove.** It is
//    listed in its own right, and often somebody else's.
//

import Foundation
import OpenHikesData

/// One hiker's request, and the mail it composes.
nonisolated struct CommunityWithdrawal: Equatable, Identifiable, Sendable {
    /// Which of the two things a hiker can publish this is about.
    enum Subject: Equatable, Sendable {
        /// A hike of their own.
        case hike
        /// Photographs they put on a trail that already existed.
        case photographs

        /// What the reviewer deletes to unpublish it.
        var publishedType: String {
            switch self {
            case .hike: CommunitySchema.listingType
            case .photographs: CommunitySchema.contributionType
            }
        }

        /// What the reviewer deletes to remove the content behind it.
        var submissionType: String {
            switch self {
            case .hike: CommunitySchema.submissionType
            case .photographs: CommunitySchema.photoSubmissionType
            }
        }
    }

    var id: String { submissionID }

    /// Whether this is about a hike or about contributed photographs.
    var kind: Subject = .hike
    /// The submission record's name. Always present: there is nothing to
    /// withdraw without one.
    var submissionID: String
    /// The published record's name, or `nil` while the submission is still in
    /// the queue.
    var listingID: String?
    /// Whether no reviewer has been told of it yet, and it may not even have
    /// arrived (``Hike/pendingCommunityQueueing``).
    var isUnfinished = false
    /// ``Hike/displayTitle``, so that a reviewer can recognize the hike.
    var title: String
    /// When the hike was walked, which tells two hikes with one name apart.
    var hikeDate: Date
    /// What the hiker typed, or empty. Trimmed on the way in.
    var note: String

    init(
        submissionID: String,
        listingID: String?,
        title: String,
        hikeDate: Date,
        kind: Subject = .hike,
        isUnfinished: Bool = false,
        note: String = ""
    ) {
        self.kind = kind
        self.submissionID = submissionID
        self.listingID = listingID
        self.isUnfinished = isUnfinished
        self.title = title
        self.hikeDate = hikeDate
        self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Built from the hiker's own row, or `nil` for a hike that was never sent.
    ///
    /// An unfinished upload is named before what the columns say
    /// (``Hike/communitySubmissionToWithdraw``), because it is the one the screen
    /// speaks of, and no listing is its own.
    init?(hike: Hike, note: String = "") {
        guard let sent = hike.communitySubmissionToWithdraw else { return nil }
        let pending = hike.pendingCommunityQueueing
        self.init(
            submissionID: sent,
            listingID: pending == nil ? hike.communityListingID : nil,
            title: hike.displayTitle,
            hikeDate: hike.date,
            isUnfinished: pending != nil,
            note: note
        )
    }

    /// The same for the photographs they put on a trail that was already
    /// listed, or `nil` when they never sent any. The title is still their own
    /// hike's.
    init?(contributedPhotosOf hike: Hike, note: String = "") {
        let pending = hike.pendingCommunityPhotoQueueing
        guard let sent = pending ?? hike.communityPhotoSubmissionID else { return nil }
        self.init(
            submissionID: sent,
            listingID: pending == nil ? hike.communityPhotoContributionID : nil,
            title: hike.displayTitle,
            hikeDate: hike.date,
            kind: .photographs,
            isUnfinished: pending != nil,
            note: note
        )
    }

    /// This request with what the hike says by now, or as it was once the hike no
    /// longer has the upload. A check can find the listing while the delete
    /// question is up, and a reviewer told of the submission alone would leave
    /// the listing standing.
    func current(on hike: Hike) -> Self {
        guard hike.isAttached else { return self }
        let latest = isAboutPhotographs
            ? Self(contributedPhotosOf: hike, note: note)
            : Self(hike: hike, note: note)
        guard let latest, latest.submissionID == submissionID else { return self }
        return latest
    }

    /// Whether a reviewer has published this.
    var isPublished: Bool { listingID != nil }

    /// Whether this is about photographs rather than about a hike.
    var isAboutPhotographs: Bool { kind == .photographs }

    /// Carries a record name, so that two requests can be told apart in a
    /// mailbox.
    var subject: String {
        "OpenHikes removal request: \(listingID ?? submissionID)"
    }

    /// Everything the reviewer needs to find the hike and delete the right
    /// records. Not localized (``CommunityReport/body``).
    var body: String {
        var lines = [
            Self.opening(kind: kind, isPublished: isPublished),
            "",
            kind == .hike ? "The hike" : "The hike the photos came from",
            "Title: \(title)",
            "Hiked: \(CommunityReport.reviewerDate.string(from: hikeDate))",
            "Status: \(reviewerStatus)",
        ]
        if !note.isEmpty {
            lines.append(contentsOf: ["", "From the hiker:", note])
        }
        lines.append(contentsOf: ["", "Records to remove"])
        if let listingID {
            lines.append("\(kind.publishedType): \(listingID)")
        }
        lines.append("\(kind.submissionType): \(submissionID)")
        lines.append("")
        lines.append(contentsOf: Self.closing(kind: kind, isPublished: isPublished))
        return lines.joined(separator: "\n")
    }

    private var reviewerStatus: String {
        if isPublished { return "published" }
        guard isUnfinished else { return "awaiting review" }
        return "not in the review queue. If there is no record of this name, the upload never arrived"
    }

    private static func opening(kind: Subject, isPublished: Bool) -> String {
        switch (kind, isPublished) {
        case (.hike, true):
            "The hiker who shared this hike is asking for it to be taken down."
        case (.hike, false):
            "The hiker who sent this submission is asking to withdraw it."
        case (.photographs, true):
            """
            The hiker who contributed these photos is asking for them to be taken down. \
            The trail itself is not part of this request.
            """
        case (.photographs, false):
            "The hiker who sent these photos is asking to withdraw them before review."
        }
    }

    /// What deleting each record does, so that a reviewer does not have to
    /// remember which of the four types is which.
    private static func closing(kind: Subject, isPublished: Bool) -> [String] {
        let first = isPublished
            ? "Deleting the \(kind.publishedType) record unlists it; deleting the"
            : "There is no \(kind.publishedType) record yet. Deleting the"
        let second = switch kind {
        case .hike: "\(kind.submissionType) record removes the route and photographs behind it."
        case .photographs: "\(kind.submissionType) record removes the photographs behind it."
        }
        return [first, second]
    }

    /// The `mailto:` this opens, or `nil` if it could not be formed.
    var mailURL: URL? {
        CommunityReport.mailURL(subject: subject, body: body)
    }

    /// The whole message as one block, to copy when there is no mail app.
    var plainText: String {
        CommunityReport.plainText(subject: subject, body: body)
    }
}

// MARK: - What the form says

/// The words ``CommunityWithdrawalSheet`` asks with.
///
/// A hiker with photographs on somebody else's trail never published a hike, so
/// nothing said about photographs may call one theirs or say others can find
/// it.
nonisolated extension CommunityWithdrawal {
    var formTitle: String {
        isAboutPhotographs
            ? String(localized: "Ask for Photo Removal")
            : String(localized: "Ask for Removal")
    }

    /// The delete question's button for this request (``HikeDeletionPrompt``).
    var askFirstTitle: String {
        isAboutPhotographs
            ? String(localized: "Ask for Photo Removal First")
            : String(localized: "Ask for Removal First")
    }

    /// The label of the row whose value is ``title``.
    var titleLabel: String {
        isAboutPhotographs
            ? String(localized: "Photos from")
            : String(localized: "Hike")
    }

    var statusValue: String {
        guard isPublished else {
            return isUnfinished
                ? String(localized: "Not yet sent for review")
                : String(localized: "Waiting for review")
        }
        // A key of its own: several languages make the word agree with what was
        // published.
        return isAboutPhotographs
            ? String(localized: "withdrawal.photos.published", defaultValue: "Published")
            : String(localized: "Published")
    }

    var statusFooter: String {
        switch (kind, isPublished) {
        case (.hike, true):
            String(localized: "Other hikers can find this hike now.")
        case (.hike, false):
            String(localized: "This was sent and has not been published yet.")
        case (.photographs, true):
            String(localized: "Other hikers can see these photos now.")
        case (.photographs, false):
            String(localized: "These photos were sent and have not been published yet.")
        }
    }

    /// No reason is required, and the form says so outright.
    var noteFooter: String {
        isAboutPhotographs
            ? String(localized: "You don’t have to give a reason. They’re your photos.")
            : String(localized: "You don’t have to give a reason. It’s your hike.")
    }

    /// What happens next, and what deleting the hike does *not* do.
    var handoffFooter: String {
        isAboutPhotographs
            ? String(localized: """
            Your request opens in your mail app. \
            Deleting this hike doesn’t take the shared photos down.
            """)
            : String(localized: """
            Your request opens in your mail app. \
            Deleting this hike doesn’t take the shared copy down.
            """)
    }
}
