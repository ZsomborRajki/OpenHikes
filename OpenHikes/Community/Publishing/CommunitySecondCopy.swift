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

    /// ``takeUp(on:insteadOf:transport:save:)`` for a hike that reads as not
    /// shared, as one reset on another device does. That device could not know
    /// of this copy and nothing tells this one, so it is asked as the hike's
    /// screen opens: no request for a hike with no such copy, and silence about
    /// a failure, which leaves the question for the next time.
    @discardableResult static func takeUpIfUnshared(
        on hike: Hike,
        transport: any CommunityPublishing
    ) async -> Bool {
        guard CommunityUploadKind.route.state(of: hike) == .notShared else { return false }
        return await (try? takeUp(on: hike, insteadOf: nil, transport: transport)) ?? false
    }

    /// Asks after each copy this device sent that the hike's columns do not
    /// name. The first that is still there gets the columns. One that the server
    /// says does not exist is let go of.
    ///
    /// - Parameter gone: The submission the columns name, just seen to be gone.
    ///   Its name is kept beside the other's unless the server has no such
    ///   record either: a listing can be missing from a query for a while.
    /// - Returns: Whether a copy took the columns.
    /// - Throws: When a question was not answered. Nothing is concluded from it.
    static func takeUp(
        on hike: Hike,
        insteadOf gone: String?,
        transport: any CommunityPublishing,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async throws -> Bool {
        // Unread, the row looks like one that names no copy.
        _ = try hike.resolveLocalState()
        let others = hike.sentCommunityPhotos
            .filter { !$0.isContribution && $0.submissionID != gone }
            .map(\.submissionID)
        for submissionID in others {
            guard canTakeUp(on: hike, insteadOf: gone) else { return false }
            let listingID = try await transport.publishedRecord(of: .route, submissionID: submissionID)
            var isThere = listingID != nil
            if !isThere { isThere = try await transport.holdsSubmission(submissionID) }
            var isGoneHeld = false
            if isThere, let gone { isGoneHeld = try await transport.holdsSubmission(gone) }

            guard canTakeUp(on: hike, insteadOf: gone) else { return false }
            guard isThere else {
                CommunityPublisher.unmarkSent(by: submissionID, on: hike)
                commit(hike, save: save)
                continue
            }
            if let gone { settle(gone, isHeld: isGoneHeld, on: hike) }
            hike.communitySubmissionID = submissionID
            hike.communityListingID = listingID
            commit(hike, save: save)
            return true
        }
        return false
    }

    /// Whether the hike is as it was when the questions began. It can be
    /// deleted, or shared again from here or from another device, while one is
    /// out.
    private static func canTakeUp(on hike: Hike, insteadOf gone: String?) -> Bool {
        hike.isAttached && hike.communitySubmissionID == gone && hike.pendingCommunityQueueing == nil
    }

    private static func settle(_ gone: String, isHeld: Bool, on hike: Hike) {
        guard isHeld else {
            CommunityPublisher.unmarkSent(by: gone, on: hike)
            return
        }
        // No photographs and no date of theirs: another device sent it, and
        // ``CommunityPublisher/unmarkSent(by:on:)`` must find none by it.
        guard !hike.sentCommunityPhotos.contains(where: { $0.submissionID == gone }) else { return }
        hike.sentCommunityPhotos.append(
            SentCommunityPhotos(submissionID: gone, photoIDs: [], sentAt: .distantPast, isContribution: false)
        )
    }

    /// A refused save costs the same questions again.
    private static func commit(_ hike: Hike, save: (ModelContext) throws -> Void) {
        guard let context = hike.modelContext else { return }
        do {
            try save(context)
        } catch {
            logger.error("Could not record a hike's second copy: \(error.localizedDescription, privacy: .public)")
        }
    }
}
