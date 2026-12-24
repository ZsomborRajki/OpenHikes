//
//  CommunityUploadCheck.swift
//  OpenHikes
//
//  The one question this app can ask about something it has uploaded, a hike
//  or contributed photographs, and the three states the answer leaves it in.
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
nonisolated enum CommunityUploadState {
    /// Sent and accepted, with no published record seen for it yet. Covers a
    /// reviewer who declined too, until the hiker asks
    /// (``CommunityWaitingCheck``).
    case awaitingReview
    /// Never sent, so the button is an offer.
    case notShared
    /// A record exists. Other people can see this.
    case published
}

extension CommunityUploadKind {
    /// Where `hike`'s upload of this kind is, by its two mirrored columns.
    func state(of hike: Hike) -> CommunityUploadState {
        // The result first, or a published upload with a cleared submission id
        // would look unsent.
        if hike[keyPath: result] != nil { return .published }
        return hike[keyPath: submission] == nil ? .notShared : .awaitingReview
    }
}

/// Asks whether an upload has been published, and remembers a yes.
@MainActor
enum CommunityUploadCheck {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// Brings `kind`'s result column up to date from its submission, asking at
    /// most one question: none without a submission, nor again once there is a
    /// result (``Hike/communityListingID``).
    ///
    /// Silent about every failure, because a screen appeared and nobody asked:
    /// *waiting for review* is still the most accurate thing to show.
    ///
    /// - Returns: Whether anything was written.
    @discardableResult static func refresh(
        _ kind: CommunityUploadKind,
        of hike: Hike,
        transport: any CommunityTransporting,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Bool {
        guard let submissionID = hike[keyPath: kind.submission],
              hike[keyPath: kind.result] == nil
        else { return false }

        let resultID: String?
        do {
            resultID = try await publishedRecord(of: kind, from: submissionID, through: transport)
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

    /// The name of the record `submissionID` was published as, or `nil` if
    /// there is none.
    static func publishedRecord(
        of kind: CommunityUploadKind,
        from submissionID: String,
        through transport: any CommunityTransporting
    ) async throws -> String? {
        switch kind {
        case .route: try await transport.publication(of: submissionID)?.id
        case .photos: try await transport.contribution(of: submissionID)
        }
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
    /// - **So do the marks of its photographs**
    ///   (``CommunityPublisher/unmarkSent(by:on:)``).
    /// - **The other upload's columns stay.** They are about records of their
    ///   own, and contributed photographs can outlive the trail.
    ///
    /// - Returns: Whether there was something to forget and that was saved. A
    ///   refused save puts everything back, and nothing is touched while this
    ///   device's own row cannot be read.
    static func forget(
        _ kind: CommunityUploadKind,
        of hike: Hike,
        save: (ModelContext) throws -> Void
    ) -> Bool {
        guard hike.isAttached,
              hike[keyPath: kind.submission] != nil || hike[keyPath: kind.result] != nil,
              let context = hike.modelContext
        else { return false }
        do {
            // Unread, the row looks empty: the photographs would stay marked,
            // with no upload left to ask about.
            _ = try hike.resolveLocalState()
        } catch {
            logger.error(
                "Could not read what an upload holds: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }

        let submissionID = hike[keyPath: kind.submission]
        let resultID = hike[keyPath: kind.result]
        let marker = hike[keyPath: kind.marker]
        let sentPhotos = hike.sentCommunityPhotos
        let photos = hike.photos
        hike[keyPath: kind.submission] = nil
        hike[keyPath: kind.result] = nil
        if marker != nil { hike[keyPath: kind.marker] = nil }
        if let submissionID { CommunityPublisher.unmarkSent(by: submissionID, on: hike) }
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
            if hike.sentCommunityPhotos != sentPhotos { hike.sentCommunityPhotos = sentPhotos }
            if hike.photos != photos { hike.photos = photos }
            logger.error(
                "Could not forget an upload locally: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
        return true
    }
}
