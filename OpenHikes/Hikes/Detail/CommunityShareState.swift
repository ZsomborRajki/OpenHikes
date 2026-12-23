//
//  CommunityShareState.swift
//  OpenHikes
//
//  Where a hike is in the community, worked out once: what the button on the
//  hike's screen says (``CommunityShareButtonAppearance``) and what its tap
//  does (``CommunityShareTap``) are both read off this one answer.
//

import Foundation

/// The one state the community button is in, of everything a hike knows about
/// its uploads.
enum CommunityShareState: Equatable {
    /// The trail is in the list already, so only the photographs can go.
    case photographs(CommunityPhotoTarget, CommunityContributionState)
    /// The hike is live. The photographs' own state comes with it, because a
    /// published hike can have some in the queue.
    case published(CommunityContributionState)
    case refused(CommunityPublishingEligibility.Reason)
    case shareable
    /// Uploaded, and the review queue was never told. `photoTarget` is where
    /// the photographs were going, when this hike alone can say.
    case unfinished(CommunityUploadKind, photoTarget: CommunityPhotoTarget?)
    /// Sent, with no listing seen. Never *rejected*: a reviewer who declined
    /// leaves the same absence as one who has not looked. See
    /// ``Hike/communityListingID``.
    case waiting

    /// The order here is the precedence. An unfinished upload is asked about
    /// first, because `publication` reads *waiting for review* for it and no
    /// person will be shown it until the hiker finishes sending. The hike's
    /// own upload outranks its photographs' after that, and eligibility is
    /// asked only of a hike never sent, because an import cannot have been.
    ///
    /// - Parameter unfinished: See ``CommunityUploadKind/unfinished(of:)``.
    init(
        publication: CommunityPublicationState,
        eligibility: CommunityPublishingEligibility,
        contribution: CommunityContributionState,
        unfinished: CommunityUploadKind?
    ) {
        if let unfinished {
            self = .unfinished(unfinished, photoTarget: eligibility.photoTarget)
            return
        }
        switch publication {
        case .awaitingReview: self = .waiting
        case .published: self = .published(contribution)
        case .notShared:
            switch eligibility {
            case .eligible: self = .shareable
            case .photographsOnly(let target, _): self = .photographs(target, contribution)
            case .refused(let reason): self = .refused(reason)
            }
        }
    }

    /// Whether the button waits for a line to be there. A hike with no line
    /// can still carry photographs, and an upload that already left has to
    /// stay within reach, to be finished or asked back.
    var needsLine: Bool {
        switch self {
        case .photographs, .unfinished: false
        case .published, .refused, .shareable, .waiting: true
        }
    }

    var tap: CommunityShareTap {
        switch self {
        // A refused hike opens the same form, which says why it cannot go.
        case .refused, .shareable: .shareForm
        case .waiting: .withdrawalForm
        case .published(let contribution): .publishedMenu(contribution)
        case .photographs(let target, .notShared): .photoForm(target)
        // Never the send form: a second set would be a second copy of the
        // same pictures.
        case .photographs(_, .awaitingReview): .photoWithdrawalForm
        case .photographs(let target, .published): .photographsMenu(target)
        case .unfinished(.route, _): .finishMenu
        case .unfinished(.photos, let target): .finishPhotosMenu(target)
        }
    }
}

/// What a tap on the community button does: opens one form where there is one
/// thing to do, and a menu where there is a choice.
enum CommunityShareTap: Equatable {
    /// *Finish Sending*, or ask for the hike back.
    case finishMenu
    /// The same choice about the photographs. The target is `nil` when this
    /// hike alone cannot say where they were going.
    case finishPhotosMenu(CommunityPhotoTarget?)
    case photoForm(CommunityPhotoTarget)
    /// Add more photographs, or ask for the ones that are live back.
    case photographsMenu(CommunityPhotoTarget)
    case photoWithdrawalForm
    case publishedMenu(CommunityContributionState)
    case shareForm
    case withdrawalForm
}
