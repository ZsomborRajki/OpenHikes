//
//  CommunityShareState.swift
//  OpenHikes
//
//  Where a hike is in the community, worked out once, for what the button says
//  (``CommunityShareButtonAppearance``) and what its tap does
//  (``CommunityShareTap``).
//

import Foundation
import OpenHikesData

/// The one state the community button is in, of everything a hike knows about
/// its uploads.
enum CommunityShareState: Equatable {
    /// The trail is in the list already, so only the photographs can go.
    case photographs(CommunityPhotoTarget, CommunityUploadState)
    /// The hike is live. The photographs' own state comes with it, because a
    /// published hike can have some in the queue.
    case published(CommunityUploadState)
    case refused(CommunityPublishingEligibility.Reason)
    case shareable
    /// Uploaded, or it may have been, and the review queue was never told
    /// (``CommunitySendOutcome/unfinished(_:)``). `photoTarget` is where
    /// the photographs were going, when this hike alone can say.
    case unfinished(CommunityUploadKind, photoTarget: CommunityPhotoTarget?)
    /// Sent, with no listing seen. Never *rejected*
    /// (``CommunityWaitingCheck``).
    case waiting

    /// The order is the precedence. An unfinished upload comes first, because
    /// `publication` reads *waiting for review* for it, and no reviewer sees
    /// it until the hiker finishes sending. Then the hike's own upload, over
    /// its photographs'. Eligibility is asked only of a hike never sent.
    ///
    /// - Parameter unfinished: See ``CommunityUploadKind/unfinished(of:)``.
    init(
        publication: CommunityUploadState,
        eligibility: CommunityPublishingEligibility,
        contribution: CommunityUploadState,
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

    /// What `hike` alone can answer. Whether it retraces a walk already sent
    /// needs a fetch, so the share form asks that: see
    /// ``CommunityPublishingCheck``.
    init(of hike: Hike) {
        self.init(
            publication: CommunityUploadKind.route.state(of: hike),
            eligibility: CommunityPublishingEligibility.of(
                importedFromListingID: hike.importedFromListingID,
                importedAuthorName: hike.importedAuthorName,
                distanceMeters: hike.distanceMeters,
                title: hike.displayTitle
            ),
            contribution: CommunityUploadKind.photos.state(of: hike),
            unfinished: CommunityUploadKind.unfinished(of: hike)
        )
    }

    var tap: CommunityShareTap {
        switch self {
        // A refused hike opens the same form, which says why it cannot go.
        case .refused, .shareable: .shareForm
        case .waiting: .waitingMenu
        case .published(let contribution): .publishedMenu(contribution)
        case .photographs(let target, .notShared): .photoForm(target)
        // Never the send form: a second set would be a second copy of the
        // same pictures.
        case .photographs(_, .awaitingReview): .waitingPhotosMenu
        case .photographs(let target, .published): .photographsMenu(target)
        case .unfinished(.route, _): .finishMenu
        case .unfinished(.photos, let target): .finishPhotosMenu(target)
        }
    }
}

/// What a tap on the community button does: opens one form where there is one
/// thing to do, and a menu where there is a choice. The form comes in a menu too
/// while photographs can be asked back, which only ``CommunityFormControl`` sees.
enum CommunityShareTap: Equatable {
    /// *Finish Sending*, or ask for the hike back.
    case finishMenu
    /// The same choice about the photographs. The target is `nil` when this
    /// hike alone cannot say where they were going.
    case finishPhotosMenu(CommunityPhotoTarget?)
    case photoForm(CommunityPhotoTarget)
    /// Add more photographs, or ask for the ones that are live back.
    case photographsMenu(CommunityPhotoTarget)
    case publishedMenu(CommunityUploadState)
    case shareForm
    /// Check whether the hike is still waiting, or ask for it back.
    case waitingMenu
    /// ``waitingMenu`` about the photographs.
    case waitingPhotosMenu

    /// Whether the form waits for the hike's line, which the share form alone
    /// sends. A menu never does: an upload that already left can be asked back
    /// while the line is not read, or cannot be.
    func isFormDisabled(by line: ShownLine) -> Bool {
        self == .shareForm && line.pointCount < 2
    }
}
