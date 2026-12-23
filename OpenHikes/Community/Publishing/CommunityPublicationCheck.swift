//
//  CommunityPublicationCheck.swift
//  OpenHikes
//
//  Where a hike is on the way from private to published: the two columns it is
//  read from, the question that brings them up to date, and how a hiker forgets
//  a listing that is gone.
//
//  What the app can know about an upload, and why there are three states, is in
//  `CommunityUploadCheck.swift`.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// How far along a hike is towards being visible to other people:
/// ``CommunityUploadState`` over ``Hike/communitySubmissionID`` and
/// ``Hike/communityListingID``.
nonisolated enum CommunityPublicationState: CommunityUploadState {
    case awaitingReview
    case notShared
    case published

    /// - Parameters:
    ///   - submissionID: ``Hike/communitySubmissionID``.
    ///   - listingID: ``Hike/communityListingID``.
    init(submissionID: String?, listingID: String?) {
        self.init(submissionID: submissionID, resultID: listingID)
    }
}

/// Asks whether a submission has been published, and remembers a yes.
@MainActor
enum CommunityPublicationCheck {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// Brings `hike`'s ``Hike/communityListingID`` up to date, by the rules of
    /// ``CommunityUploadCheck/refreshUploadResult(of:submission:result:asking:reportingFailureAs:save:)``.
    ///
    /// - Returns: Whether anything was written.
    @discardableResult static func refresh(
        _ hike: Hike,
        transport: any CommunityTransporting,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Bool {
        await CommunityUploadCheck.refreshUploadResult(
            of: hike,
            submission: \.communitySubmissionID,
            result: \.communityListingID,
            // Only the id: the rest of the listing is the public copy's.
            asking: { try await transport.publication(of: $0)?.id },
            reportingFailureAs: .init(
                couldNotAsk: "Could not check whether a hike is published",
                couldNotRecord: "Saw a hike go live but could not record it locally"
            ),
            save: save
        )
    }

    /// Whether a listing still exists for `hike`'s submission, asked because
    /// the hiker tapped and never because a screen appeared, which would cost a
    /// request on every open.
    ///
    /// **A `nil` means taken down here, and does not in
    /// ``refresh(_:transport:save:)``.** There it also covers a reviewer who
    /// has not looked and one who declined. Here a listing was seen at least
    /// once.
    ///
    /// Throws, because a hiker who asked is owed the failure. Writes nothing:
    /// queries are eventually consistent, so the screen confirms before
    /// ``forgetPublication(_:save:)`` acts on it.
    static func liveness(
        of hike: Hike,
        transport: any CommunityTransporting
    ) async throws -> Liveness {
        guard let submissionID = hike.communitySubmissionID,
              hike.communityListingID != nil
        else { return .notPublished }

        let listing = try await transport.publication(of: submissionID)

        // The hike may have been deleted while the request was out, or shared
        // again from another device.
        guard hike.isAttached,
              hike.communitySubmissionID == submissionID,
              hike.communityListingID != nil
        else { return .notPublished }

        return listing == nil ? .takenDown : .live
    }

    /// Forgets that `hike` was ever shared, so that a corrected walk can be
    /// sent. Only for a listing that was just seen to be gone, because what
    /// goes is the two record names a removal request quotes.
    ///
    /// - **Both columns, never one.** With only the listing cleared, the hike
    ///   would read *waiting for review* about a submission that is gone, and
    ///   would go on counting as shared
    ///   (``CommunityPublishingCheck/alreadyShared(in:excluding:fetch:)``).
    /// - **The device-local marker goes too** (``Hike/unqueuedSubmissionID``),
    ///   or it would read as a debt again and offer *Finish Sending* for a
    ///   submission this hike has forgotten.
    /// - **The photograph columns stay.** They are about records of their own,
    ///   which can outlive the trail.
    ///
    /// - Returns: Whether the hike was reset and the reset saved. A refused
    ///   save puts everything back.
    @discardableResult static func forgetPublication(
        _ hike: Hike,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Bool {
        guard hike.isAttached,
              hike.communitySubmissionID != nil || hike.communityListingID != nil,
              let context = hike.modelContext
        else { return false }

        let submissionID = hike.communitySubmissionID
        let listingID = hike.communityListingID
        let unqueuedSubmissionID = hike.unqueuedSubmissionID
        hike.communitySubmissionID = nil
        hike.communityListingID = nil
        if unqueuedSubmissionID != nil { hike.unqueuedSubmissionID = nil }
        do {
            try save(context)
        } catch {
            // Put back by hand, because `context.rollback()` would also discard
            // what else the hiker has changed. Left cleared, the next save
            // would make the refused reset last, and nothing asks again about a
            // hike without a submission.
            hike.communitySubmissionID = submissionID
            hike.communityListingID = listingID
            if unqueuedSubmissionID != nil { hike.unqueuedSubmissionID = unqueuedSubmissionID }
            logger.error(
                """
                Could not forget a hike's publication locally: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return false
        }
        return true
    }
}

extension CommunityPublicationCheck {
    /// What asking after a published hike's listing came back with. *There was
    /// nothing to ask* is a case of its own: read as *taken down*, a hike that
    /// was shared again in the meantime would lose the columns of a live
    /// submission.
    nonisolated enum Liveness: Equatable, Sendable {
        /// A listing still points at the submission.
        case live
        /// None does any more, and one did once.
        case takenDown
        /// This hike is not published, so the question did not apply.
        case notPublished
    }
}
