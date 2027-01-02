//
//  CommunityPublicationCheck.swift
//  OpenHikes
//
//  Whether a hike that was published still is, asked because the hiker tapped,
//  and how they forget a listing that is gone.
//

import Foundation
import OpenHikesData
import SwiftData

@MainActor
enum CommunityPublicationCheck {
    /// Whether a listing still exists for `hike`'s submission, asked because
    /// the hiker tapped and never because a screen appeared, which would cost a
    /// request on every open.
    ///
    /// **A `nil` means taken down here, and does not in
    /// ``CommunityUploadCheck/refresh(_:of:transport:save:)``.** There it also
    /// covers a reviewer who has not looked and one who declined. Here a listing
    /// was seen at least once.
    ///
    /// Throws, because a hiker who asked is owed the failure. Writes nothing:
    /// queries are eventually consistent, so the screen confirms before
    /// ``forgetPublication(_:submissionID:save:)`` acts on it.
    static func liveness(
        of hike: Hike,
        transport: any CommunityPublishing
    ) async throws -> Liveness {
        guard let submissionID = hike.communitySubmissionID,
              hike.communityListingID != nil
        else { return .notPublished }

        let listingID = try await transport.publishedRecord(of: .route, submissionID: submissionID)

        // The hike may have been deleted while the request was out, or shared
        // again from another device.
        guard hike.isAttached,
              hike.communitySubmissionID == submissionID,
              hike.communityListingID != nil
        else { return .notPublished }

        return listingID == nil ? .takenDown(submissionID: submissionID) : .live
    }

    /// Forgets that `hike` was ever shared, so that a corrected walk can be
    /// sent. Only for a listing that was just seen to be gone, because what
    /// goes is the two record names a removal request quotes.
    ///
    /// - Parameter submissionID: The one the answer was about. An upload that
    ///   took its place since, from another device, is kept.
    /// - Returns: Whether the hike was reset and the reset saved
    ///   (``CommunityUploadCheck/forget(_:of:save:)``).
    @discardableResult static func forgetPublication(
        _ hike: Hike,
        submissionID: String,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Bool {
        guard hike.isAttached, hike.communitySubmissionID == submissionID else { return false }
        return CommunityUploadCheck.forget(.route, of: hike, save: save)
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
        case takenDown(submissionID: String)
        /// This hike is not published, so the question did not apply.
        case notPublished
    }
}
