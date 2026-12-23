//
//  CommunityWaitingCheck.swift
//  OpenHikes
//
//  Whether an upload that reads *waiting for review* still is, asked because
//  the hiker tapped. A decline deletes the submission, and so does a removal
//  request honored before publication, so the app can see that one is gone and
//  never why.
//

import Foundation
import OpenHikesData
import SwiftData

@MainActor
enum CommunityWaitingCheck {
    /// Where the upload `hike` reads as waiting for has got to.
    ///
    /// The published record is asked for first, and the submission by its name
    /// after it. Only the second can answer ``Standing/gone(submissionID:)``:
    /// a query may not see a new listing for a while, but publishing leaves the
    /// submission in place, so a hike published moments ago reads as waiting
    /// and never as gone.
    ///
    /// Writes a *yes* down, as ``CommunityPublicationCheck/refresh(_:transport:save:)``
    /// does, and nothing else.
    ///
    /// - Throws: Whenever either question was not answered. A failure is never
    ///   read as gone.
    static func standing(
        of kind: CommunityUploadKind,
        hike: Hike,
        transport: any CommunityTransporting,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async throws -> Standing {
        guard let submissionID = hike[keyPath: kind.submission],
              hike[keyPath: kind.result] == nil
        else { return .notWaiting }

        if let resultID = try await publishedRecord(of: kind, from: submissionID, through: transport) {
            let recorded = CommunityUploadCheck.record(resultID, of: submissionID, as: kind, on: hike, save: save)
            return recorded ? .published : .notWaiting
        }

        let isThere = try await transport.holdsSubmission(submissionID)
        // The hike may have been deleted, published or sent again while the
        // request was out.
        guard kind.isWaiting(for: submissionID, on: hike) else { return .notWaiting }
        return isThere ? .waiting : .gone(submissionID: submissionID)
    }

    /// Forgets an upload that was just seen to be gone, so that the hike or its
    /// photographs can be sent again.
    ///
    /// - Parameter submissionID: The one the answer was about. An upload sent or
    ///   published since, from another device too, is kept.
    /// - Returns: Whether it was forgotten and that saved.
    static func forget(
        _ kind: CommunityUploadKind,
        submissionID: String,
        of hike: Hike,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Bool {
        guard kind.isWaiting(for: submissionID, on: hike) else { return false }
        return CommunityUploadCheck.forget(kind, of: hike, save: save)
    }

    private static func publishedRecord(
        of kind: CommunityUploadKind,
        from submissionID: String,
        through transport: any CommunityTransporting
    ) async throws -> String? {
        switch kind {
        case .route: try await transport.publication(of: submissionID)?.id
        case .photos: try await transport.contribution(of: submissionID)
        }
    }
}

extension CommunityWaitingCheck {
    /// What asking after a waiting upload came back with.
    nonisolated enum Standing: Equatable, Sendable {
        /// The server says there is no such submission, and nothing published
        /// from it.
        case gone(submissionID: String)
        /// This upload is not waiting any more, so the question did not apply.
        case notWaiting
        case published
        case waiting
    }
}

extension CommunityUploadKind {
    /// Whether `hike` is still waiting for the upload `submissionID` names.
    func isWaiting(for submissionID: String, on hike: Hike) -> Bool {
        hike.isAttached && hike[keyPath: submission] == submissionID && hike[keyPath: result] == nil
    }
}
