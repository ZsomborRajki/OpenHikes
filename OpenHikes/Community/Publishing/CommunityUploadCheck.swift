//
//  CommunityUploadCheck.swift
//  OpenHikes
//
//  The one question this app can ask about something it has uploaded, and the
//  three states the answer leaves a hike in. ``CommunityPublicationCheck`` asks
//  it about a hike and ``CommunityContributionCheck`` about contributed
//  photographs.
//
//  **Three states, and never *rejected*.** This asks only whether a published
//  record exists for the submission, and a reviewer who has not looked yet and
//  one who declined leave the same absence. That the submission itself is gone,
//  though never why, is ``CommunityWaitingCheck``'s to find, when the hiker
//  asks.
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
    /// reviewer who declined too, until the hiker asks
    /// (``CommunityWaitingCheck``).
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

    /// Brings `kind`'s result column up to date from its submission, asking at
    /// most one question and only when there is one worth asking.
    ///
    /// Silent about every failure, because a screen appeared and nobody asked:
    /// *waiting for review* is still the most accurate thing to show.
    ///
    /// - Parameter ask: The question, about the submission's name. Not asked
    ///   without one, nor again once there is a result
    ///   (``Hike/communityListingID``).
    /// - Returns: Whether anything was written.
    @discardableResult static func refreshUploadResult(
        of kind: CommunityUploadKind,
        on hike: Hike,
        asking ask: (String) async throws -> String?,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Bool {
        guard let submissionID = hike[keyPath: kind.submission],
              hike[keyPath: kind.result] == nil
        else { return false }

        let resultID: String?
        do {
            resultID = try await ask(submissionID)
        } catch {
            logger.debug(
                """
                Could not check whether an upload is published \
                (\(String(describing: kind), privacy: .public)): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return false
        }
        guard let resultID else { return false }
        return record(resultID, of: submissionID, as: kind, on: hike, save: save)
    }

    /// Writes down that `submissionID` was published as `resultID`.
    ///
    /// - Returns: Whether the hike still has that submission, so that the answer
    ///   was one about it.
    static func record(
        _ resultID: String,
        of submissionID: String,
        as kind: CommunityUploadKind,
        on hike: Hike,
        save: (ModelContext) throws -> Void
    ) -> Bool {
        // Deleted while the request was out.
        guard hike.isAttached else { return false }
        // Asked again after the wait, because a second send, from here or from
        // another device through the mirrored columns, replaces the submission
        // and clears the result. Written beside it, this answer would report
        // *published* about a copy no reviewer has seen, and nothing would ask
        // about the new one.
        guard hike[keyPath: kind.submission] == submissionID else { return false }
        hike[keyPath: kind.result] = resultID
        guard let context = hike.modelContext else { return false }
        do {
            try save(context)
        } catch {
            // Costs a repeated check on the next launch: this column is only a
            // copy of a public fact.
            logger.error(
                """
                Saw an upload go live but could not record it locally \
                (\(String(describing: kind), privacy: .public)): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
        return true
    }

    /// Clears everything `hike` remembers about one of its uploads. Callers
    /// first make sure that the upload is gone.
    ///
    /// - **Both columns, never one.** With only the result cleared, the hike
    ///   would read *waiting for review* about a submission that is gone, and
    ///   would go on counting as shared
    ///   (``CommunityPublishingCheck/alreadyShared(in:excluding:fetch:)``).
    /// - **The device-local marker goes too** (``CommunityUploadKind/marker``),
    ///   or it would read as a debt again and offer *Finish Sending* for a
    ///   submission this hike has forgotten.
    /// - **The other upload's columns stay.** They are about records of their
    ///   own, and contributed photographs can outlive the trail.
    ///
    /// - Returns: Whether there was something to forget and that was saved. A
    ///   refused save puts everything back.
    static func forget(
        _ kind: CommunityUploadKind,
        of hike: Hike,
        save: (ModelContext) throws -> Void
    ) -> Bool {
        guard hike.isAttached,
              hike[keyPath: kind.submission] != nil || hike[keyPath: kind.result] != nil,
              let context = hike.modelContext
        else { return false }

        let submissionID = hike[keyPath: kind.submission]
        let resultID = hike[keyPath: kind.result]
        let marker = hike[keyPath: kind.marker]
        hike[keyPath: kind.submission] = nil
        hike[keyPath: kind.result] = nil
        if marker != nil { hike[keyPath: kind.marker] = nil }
        do {
            try save(context)
        } catch {
            // Put back by hand, because `context.rollback()` would also discard
            // what else the hiker has changed. Left cleared, the next save
            // would make the refused reset last, and nothing asks again about a
            // hike without a submission.
            hike[keyPath: kind.submission] = submissionID
            hike[keyPath: kind.result] = resultID
            if marker != nil { hike[keyPath: kind.marker] = marker }
            logger.error(
                "Could not forget an upload locally: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
        return true
    }
}
