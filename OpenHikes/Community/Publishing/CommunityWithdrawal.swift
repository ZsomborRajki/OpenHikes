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
//  - **Every set of photographs is named**, because this is the one way to ask
//    for any of them. The hiker says in the note which to leave. So is every
//    copy of the hike that this device knows of: two devices can each have
//    shared it.
//

import Algorithms
import Foundation
import OpenHikesData

/// One hiker's request, and the mail it composes.
nonisolated struct CommunityWithdrawal: Equatable, Identifiable, Sendable {
    /// A copy of the hike, or a set of photographs, beside the one
    /// ``submissionID`` names.
    struct OtherUpload: Equatable, Sendable {
        var submissionID: String
        /// Its published record's name, where the hike's column has it.
        var publishedID: String?
    }

    var id: String { submissionID }

    /// Whether this is about a hike or about contributed photographs.
    var kind: CommunityUploadKind = .route
    /// The submission record's name. Always present: there is nothing to
    /// withdraw without one.
    var submissionID: String
    /// The published record's name, or `nil` while the submission is still in
    /// the queue.
    var listingID: String?
    /// Whether no reviewer has been told of it yet, and it may not even have
    /// arrived (``Hike/pendingCommunityQueueing``).
    var isUnfinished = false
    /// Whether the set after this one was found to be gone, which leaves no
    /// column to say how far this one got.
    var isStatusUnknown = false
    /// The other uploads of this kind sent from the hike.
    var others: [OtherUpload] = []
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
        kind: CommunityUploadKind = .route,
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
        let kept = hike.sentCommunityPhotos.filter { !$0.isContribution }.map(\.submissionID)
        others = Self.others(
            kept,
            and: hike.communitySubmissionID,
            publishedAs: hike.communityListingID,
            beside: sent
        )
    }

    /// The same for the photographs they put on a trail that was already
    /// listed, or `nil` when they never sent any. The title is still their own
    /// hike's.
    ///
    /// The set the screen speaks of comes first: the unfinished one, or else the
    /// last. The others follow it.
    init?(contributedPhotosOf hike: Hike, note: String = "") {
        let pending = hike.pendingCommunityPhotoQueueing
        let last = hike.communityPhotoSubmissionID
        let kept = hike.contributedPhotoSubmissions
        guard let sent = pending ?? last ?? kept.last else { return nil }
        self.init(
            submissionID: sent,
            listingID: pending == nil && last != nil ? hike.communityPhotoContributionID : nil,
            title: hike.displayTitle,
            hikeDate: hike.date,
            kind: .photos,
            isUnfinished: pending != nil,
            note: note
        )
        isStatusUnknown = pending == nil && last == nil
        others = Self.others(kept, and: last, publishedAs: hike.communityPhotoContributionID, beside: sent)
    }

    /// The uploads to name beside `sent`: those `kept` elsewhere than in the
    /// hike's columns, and then the `last` one, which the columns name.
    private static func others(
        _ kept: [String],
        and last: String?,
        publishedAs lastPublishedID: String?,
        beside sent: String
    ) -> [OtherUpload] {
        (kept + [last].compactMap(\.self)).uniqued().filter { $0 != sent }.map { name in
            OtherUpload(submissionID: name, publishedID: name == last ? lastPublishedID : nil)
        }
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
        guard let latest, latest.names(submissionID) else { return self }
        return latest
    }

    private func names(_ submissionID: String) -> Bool {
        self.submissionID == submissionID || others.contains { $0.submissionID == submissionID }
    }

    /// Whether a reviewer has published this.
    var isPublished: Bool { listingID != nil }

    /// Whether this is about photographs rather than about a hike.
    var isAboutPhotographs: Bool { kind == .photos }

    /// Whether one status is true of everything asked about.
    var hasOneStatus: Bool { others.isEmpty && !isStatusUnknown }

    /// Carries a record name, so that two requests can be told apart in a
    /// mailbox.
    var subject: String {
        "OpenHikes removal request: \(listingID ?? submissionID)"
    }

    /// Everything the reviewer needs to find the hike and delete the right
    /// records. Not localized (``CommunityReport/body``).
    var body: String {
        // One of several uploads may be live, whatever became of the last.
        let mayBePublished = isPublished || !hasOneStatus
        var lines = [
            Self.opening(kind: kind, isPublished: mayBePublished),
            "",
            kind == .route ? "The hike" : "The hike the photos came from",
            "Title: \(title)",
            "Hiked: \(CommunityReport.reviewerDate.string(from: hikeDate))",
            "Status: \(reviewerStatus)",
        ]
        if !others.isEmpty {
            let counted = kind == .route ? "Copies of the hike" : "Sets of photos"
            lines.append("\(counted): \(others.count + 1). The status is that of the first one below.")
        }
        if !note.isEmpty {
            lines.append(contentsOf: ["", "From the hiker:", note])
        }
        lines.append(contentsOf: ["", "Records to remove"])
        if hasOneStatus {
            if let listingID {
                lines.append("\(kind.publishedType): \(listingID)")
            }
            lines.append("\(kind.submissionType): \(submissionID)")
        } else {
            let first = OtherUpload(submissionID: submissionID, publishedID: listingID)
            lines.append(contentsOf: Self.records(of: first, kind))
        }
        for other in others {
            lines.append("")
            lines.append(contentsOf: Self.records(of: other, kind))
        }
        lines.append("")
        lines.append(contentsOf: aboutSeveral)
        lines.append(contentsOf: Self.closing(kind: kind, isPublished: mayBePublished))
        return lines.joined(separator: "\n")
    }

    /// The two records of an upload, the published one by a guess where the app
    /// does not know its name.
    private static func records(of upload: OtherUpload, _ kind: CommunityUploadKind) -> [String] {
        let published = upload.publishedID ?? "\(kind.publishedName(forSubmission: upload.submissionID)) (a guess)"
        return ["\(kind.publishedType): \(published)", "\(kind.submissionType): \(upload.submissionID)"]
    }

    /// What a reviewer has to know of more uploads than one, or of a guess.
    private var aboutSeveral: [String] {
        let noun = kind == .route ? "copy" : "set"
        var notes: [String] = []
        if !others.isEmpty {
            notes += ["Every \(noun) is to go, unless the hiker says otherwise above."]
            // A reset on another device takes the name out of the hike's
            // columns, and not off the list here.
            if kind == .route { notes += ["A copy after the first may be gone already."] }
            notes += [""]
        }
        if !hasOneStatus, listingID == nil || others.contains(where: { $0.publishedID == nil }) {
            let guess = """
            A guess is the name the app publishes a \(noun) under now. Earlier ones have other names: if there is \
            no such record, look for the \(kind.publishedType) whose \(kind.backReference) is the submission. \
            If there is none, only the submission can be left to delete.
            """
            notes += [guess, ""]
        }
        return notes
    }

    private var reviewerStatus: String {
        if isPublished { return "published" }
        if isStatusUnknown { return "not known to the app" }
        guard isUnfinished else { return "awaiting review" }
        return "not in the review queue. If there is no record of this name, the upload never arrived"
    }

    private static func opening(kind: CommunityUploadKind, isPublished: Bool) -> String {
        switch (kind, isPublished) {
        case (.route, true):
            "The hiker who shared this hike is asking for it to be taken down."
        case (.route, false):
            "The hiker who sent this submission is asking to withdraw it."
        case (.photos, true):
            """
            The hiker who contributed these photos is asking for them to be taken down. \
            The trail itself is not part of this request.
            """
        case (.photos, false):
            "The hiker who sent these photos is asking to withdraw them before review."
        }
    }

    /// What deleting each record does, so that a reviewer does not have to
    /// remember which of the four types is which.
    private static func closing(kind: CommunityUploadKind, isPublished: Bool) -> [String] {
        let first = isPublished
            ? "Deleting the \(kind.publishedType) record unlists it; deleting the"
            : "There is no \(kind.publishedType) record yet. Deleting the"
        let second = switch kind {
        case .route: "\(kind.submissionType) record removes the route and photos behind it."
        case .photos: "\(kind.submissionType) record removes the photos behind it."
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

    /// `nil` where no one status is true of every set. Of a hike's copies it is
    /// the first one's, which is what the hike's own screen says.
    var statusValue: String? {
        guard hasOneStatus || kind == .route else { return nil }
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
        guard hasOneStatus || kind == .route else {
            return String(
                localized: """
                Your request is for every set of photos you sent from this hike. \
                To keep some of them, say which below.
                """
            )
        }
        return switch (kind, isPublished) {
        case (.route, true):
            String(localized: "Other hikers can find this hike now.")
        case (.route, false):
            String(localized: "This was sent and has not been published yet.")
        case (.photos, true):
            String(localized: "Other hikers can see these photos now.")
        case (.photos, false):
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
