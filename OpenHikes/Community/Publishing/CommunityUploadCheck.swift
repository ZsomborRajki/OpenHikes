//
//  CommunityUploadCheck.swift
//  OpenHikes
//
//  The one question this app can ask about something it has uploaded, and the
//  three states the answer leaves a hike in. ``CommunityPublicationCheck`` asks
//  it about a hike and ``CommunityContributionCheck`` about contributed
//  photographs.
//
//  **Three states, and never *rejected*.** The app can know that a published
//  record exists for its submission, and nothing else. A decline leaves no
//  record (``CommunitySchema``), so a reviewer who has not looked yet and one
//  who declined look the same from here.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// How far along an upload is towards being visible to other people. Derived
/// from two columns and never stored as a third, which could disagree with
/// them.
nonisolated protocol CommunityUploadState: Equatable, Sendable {
    /// Sent and accepted, with no published record seen for it yet. Covers a
    /// reviewer who declined too (see this file's header).
    static var awaitingReview: Self { get }
    /// Never sent, so the button is an offer.
    static var notShared: Self { get }
    /// A record exists. Other people can see this.
    static var published: Self { get }
}

// `nonisolated`, because an unannotated extension is main-actor isolated here
// and both conformers are not.
nonisolated extension CommunityUploadState {
    /// - Parameters:
    ///   - submissionID: The record name the upload was accepted under.
    ///   - resultID: The published record's name, if one has been seen.
    init(submissionID: String?, resultID: String?) {
        // The result first, or a published upload with a cleared submission id
        // would look unsent.
        if resultID != nil {
            self = .published
        } else if submissionID != nil {
            self = .awaitingReview
        } else {
            self = .notShared
        }
    }

    /// Whether sending now would make a *second* upload of the same thing. A
    /// submission is write-once, so it would stand beside the first. The form
    /// says so before it sends one.
    var wouldDuplicate: Bool { self != .notShared }
}

/// The shared half of both checks: ask once, and write the answer down.
@MainActor
enum CommunityUploadCheck {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// What to log when a check gives up, per caller.
    struct FailureMessages {
        /// Logged at `debug` when the question could not be asked.
        let couldNotAsk: String
        /// Logged at `error` when the answer could not be written down.
        let couldNotRecord: String
    }

    /// Brings `result` up to date from `submission`, asking at most one
    /// question and only when there is one worth asking.
    ///
    /// Silent about every failure, because a screen appeared and nobody asked:
    /// *waiting for review* is still the most accurate thing to show.
    ///
    /// - Parameters:
    ///   - submission: The column holding the record name the upload was
    ///     accepted under. With `nil` there is nothing to ask about.
    ///   - result: The column a *yes* is written to. Once it has one, nothing is
    ///     asked again (``Hike/communityListingID``).
    ///   - asking: The question.
    /// - Returns: Whether anything was written.
    @discardableResult static func refreshUploadResult(
        of hike: Hike,
        submission: ReferenceWritableKeyPath<Hike, String?>,
        result: ReferenceWritableKeyPath<Hike, String?>,
        asking ask: (String) async throws -> String?,
        reportingFailureAs messages: FailureMessages,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Bool {
        guard let submissionID = hike[keyPath: submission],
              hike[keyPath: result] == nil
        else { return false }

        let resultID: String?
        do {
            resultID = try await ask(submissionID)
        } catch {
            logger.debug(
                """
                \(messages.couldNotAsk, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return false
        }
        guard let resultID else { return false }

        // Deleted while the request was out.
        guard hike.isAttached else { return false }
        // Asked again after the wait, because a second send, from here or from
        // another device through the mirrored columns, replaces the submission
        // and clears the result. Written beside it, this answer would report
        // *published* about a copy no reviewer has seen, and nothing would ask
        // about the new one.
        guard hike[keyPath: submission] == submissionID else { return false }
        hike[keyPath: result] = resultID
        guard let context = hike.modelContext else { return false }
        do {
            try save(context)
        } catch {
            // Costs a repeated check on the next launch: this column is only a
            // copy of a public fact.
            logger.error(
                """
                \(messages.couldNotRecord, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
        return true
    }
}
