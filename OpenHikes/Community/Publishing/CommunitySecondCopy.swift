//
//  CommunitySecondCopy.swift
//  OpenHikes
//
//  A hike that two devices shared at once has two copies, and its columns name
//  one. The other is named only by ``HikeLocalState/sentCommunityPhotos``, on
//  the device that sent it. Once the first is gone, this puts the other in its
//  place, so that the menu, the removal request and the delete question speak
//  of it.
//

import Foundation
import OpenHikesData
import os
import SwiftData

@MainActor
enum CommunitySecondCopy {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// Asks after each copy this device sent that the hike's columns do not
    /// name. The first that is still there gets the columns. One that the server
    /// says does not exist is let go of.
    ///
    /// - Parameter gone: The submission the columns name, just seen to be gone,
    ///   or `nil` for a hike that names none. Its name is kept beside the
    ///   other's unless the server has no such record either: a listing can be
    ///   missing from a query for a while.
    /// - Returns: Whether a copy took the columns.
    /// - Throws: When a question was not answered. Nothing is concluded from it.
    @discardableResult static func takeUp(
        on hike: Hike,
        insteadOf gone: String?,
        transport: any CommunityPublishing
    ) async throws -> Bool {
        // Unread, the row looks like one that names no copy.
        _ = try hike.resolveLocalState()
        let others = hike.sentCommunityPhotos.filter { !$0.isContribution && $0.submissionID != gone }
        for submissionID in others.map(\.submissionID) {
            guard canTakeUp(on: hike, insteadOf: gone) else { return false }
            let listingID = try await transport.publishedRecord(of: .route, submissionID: submissionID)
            var isThere = listingID != nil
            if !isThere { isThere = try await transport.holdsSubmission(submissionID) }
            var isGoneHeld = false
            if isThere, let gone { isGoneHeld = try await transport.holdsSubmission(gone) }

            guard canTakeUp(on: hike, insteadOf: gone) else { return false }
            if isThere {
                if let gone { replace(gone, isHeld: isGoneHeld, with: submissionID, on: hike) }
                hike.communitySubmissionID = submissionID
                hike.communityListingID = listingID
            } else {
                CommunityPublisher.unmarkSent(by: submissionID, on: hike)
            }
            do {
                try hike.modelContext?.save()
            } catch {
                // Costs the same questions again.
                logger.error("Could not record a hike's second copy: \(error.localizedDescription, privacy: .public)")
            }
            if isThere { return true }
        }
        return false
    }

    /// Whether the hike is as it was when the questions began. It can be
    /// deleted, or shared again from here or from another device, while one is
    /// out. An upload that may still land is *Finish Sending*'s to ask about.
    private static func canTakeUp(on hike: Hike, insteadOf gone: String?) -> Bool {
        hike.isAttached && hike.communitySubmissionID == gone && hike.pendingCommunityQueueing == nil
    }

    private static func replace(_ gone: String, isHeld: Bool, with submissionID: String, on hike: Hike) {
        // An edit made while the hike named the first copy is in neither.
        if hike.routeEdit?.editedUnderSubmissionID == gone {
            hike.routeEdit?.editedUnderSubmissionID = submissionID
        }
        if !isHeld {
            CommunityPublisher.unmarkSent(by: gone, on: hike)
        } else if !hike.sentCommunityPhotos.contains(where: { $0.submissionID == gone }) {
            // No photographs and no date of theirs: another device sent it, and
            // ``CommunityPublisher/unmarkSent(by:on:)`` must find none by it.
            hike.sentCommunityPhotos.append(
                SentCommunityPhotos(submissionID: gone, photoIDs: [], sentAt: .distantPast, isContribution: false)
            )
        }
    }
}
