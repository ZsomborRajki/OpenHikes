//
//  CommunityShareButtonAppearance.swift
//  OpenHikes
//
//  What the community button on a hike's screen looks like and says, for each
//  ``CommunityShareState``.
//
//  *Waiting for a person* and *uploaded, but the queue has not heard* are each
//  one fact whether a hike or its photographs were sent, so each is one glyph,
//  and the label says which was sent.
//

import Foundation

/// The community button's glyph and what VoiceOver says about it.
struct CommunityShareButtonAppearance {
    /// The SF Symbol the toolbar draws.
    let symbol: String
    /// Spoken in place of the glyph, which says nothing on its own.
    let label: String
    /// Spoken after the label, for the states where the glyph alone does not
    /// say what a tap will do. Empty where it does.
    let hint: String

    init(_ state: CommunityShareState) {
        switch state {
        case .unfinished(let kind, _):
            self = Self.uploadedNotQueued(kind)
        case .shareable:
            self.init(
                symbol: "person.2",
                label: String(localized: "Share with the community"),
                // The glyph and the label already say it, and a hint that
                // repeats the label is a second thing to listen to for no
                // second fact.
                hint: ""
            )
        case .refused(let reason):
            self.init(
                symbol: "person.2.slash",
                label: reason.shortLabel,
                hint: String(localized: "Opens an explanation of why this hike can’t be shared.")
            )
        case .photographs(_, let contribution):
            self = Self.photographs(contribution)
        case .waiting:
            self.init(
                symbol: "hourglass",
                label: String(localized: "Waiting for review"),
                hint: String(
                    localized: """
                    Sent. It appears for other hikers once a person has checked it. \
                    Opens a request to withdraw it.
                    """
                )
            )
        case .published(let contribution):
            // The glyph and the label are the hike's whatever its photographs
            // are doing, and the hint names those.
            self.init(
                symbol: "person.2.fill",
                label: String(localized: "Published to the community"),
                hint: Self.publishedHint(contribution)
            )
        }
    }

    private init(symbol: String, label: String, hint: String) {
        self.symbol = symbol
        self.label = label
        self.hint = hint
    }

    /// An upload that is on the server and that no reviewer will be shown until
    /// the hiker finishes sending it.
    ///
    /// Worded for what is true rather than for what is reassuring: the upload
    /// *is* there, it has *not* been sent for review, and the hiker can finish
    /// it or take it back. Nothing here says it is waiting, because nobody is
    /// waiting on it.
    private static func uploadedNotQueued(_ kind: CommunityUploadKind) -> Self {
        switch kind {
        case .route:
            Self(
                symbol: "exclamationmark.icloud",
                label: String(localized: "Finish sending to the community"),
                hint: String(
                    localized: """
                    Uploaded, but not yet sent for review, so it can’t appear for \
                    other hikers. Finish sending it, or ask for it to be taken down.
                    """
                )
            )
        case .photos:
            Self(
                symbol: "exclamationmark.icloud",
                label: String(localized: "Finish sending your photos"),
                hint: String(
                    localized: """
                    Your photos are uploaded, but not yet sent for review, so they \
                    can’t appear on the trail. Finish sending them, or ask for them \
                    to be taken down.
                    """
                )
            )
        }
    }

    /// A trail the list already has, where only the photographs can go.
    private static func photographs(_ contribution: CommunityContributionState) -> Self {
        switch contribution {
        case .notShared:
            Self(
                symbol: "photo.badge.plus",
                label: String(localized: "Add your photos to this trail"),
                hint: String(
                    localized: """
                    This trail is already in the community list. Opens a form to add \
                    your photos to it.
                    """
                )
            )
        case .awaitingReview:
            Self(
                symbol: "hourglass",
                label: String(localized: "Photos waiting for review"),
                hint: String(
                    localized: """
                    Sent. They appear on the trail once a person has checked them. \
                    Opens a request to withdraw them.
                    """
                )
            )
        case .published:
            Self(
                symbol: "photo.badge.checkmark",
                label: String(localized: "Photos published to this trail"),
                hint: String(localized: "Add more photos, or ask for yours to be taken down.")
            )
        }
    }

    /// What a live hike's menu holds, which depends on where its photographs
    /// are rather than on the hike — the hike is published and stays that way.
    private static func publishedHint(_ contribution: CommunityContributionState) -> String {
        switch contribution {
        case .notShared:
            String(
                localized: """
                Live for other hikers. Add photos you’ve taken since, or ask \
                for the hike to be taken down.
                """
            )
        case .awaitingReview:
            String(
                localized: """
                Live, and the photos you added are waiting for a person to \
                check them. Opens a request to withdraw them, or the hike.
                """
            )
        case .published:
            String(localized: "Add more photos, or ask for them, or the hike, to be taken down.")
        }
    }
}
