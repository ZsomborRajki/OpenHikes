//
//  CommunityUploadQueueing.swift
//  OpenHikes
//
//  What this device writes down when an upload landed, and the repair for one
//  the review queue was never told about (see `CommunityQueueing.swift`).
//
//  An upload is recorded in one commit, with the photograph stamps:
//
//  - **The mirrored submission column**, whether or not the queue heard: it is
//    the only handle a hiker has on the upload.
//  - **The mirrored result column**, cleared, because it answers about the
//    submission the other column named before.
//  - **The device-local marker** (``HikeLocalState/unqueuedSubmissionID`` and
//    its photo twin), set only when the notice failed. Not mirrored, because
//    this device owes that write.
//
//  ``CommunityUploadQueueing/finish(_:hike:transport:save:)`` sends the notice
//  and nothing else. It never uploads again.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// Which of a hike's two uploads is being talked about, by the columns each
/// uses.
enum CommunityUploadKind {
    /// Photographs contributed to a trail that was already in the list.
    case photos
    /// The hike itself, with its details and pictures.
    case route

    /// The mirrored column naming the submission this hike last sent.
    var submission: ReferenceWritableKeyPath<Hike, String?> {
        switch self {
        case .route: \Hike.communitySubmissionID
        case .photos: \Hike.communityPhotoSubmissionID
        }
    }

    /// The mirrored column a reviewer's *yes* is cached in.
    var result: ReferenceWritableKeyPath<Hike, String?> {
        switch self {
        case .route: \Hike.communityListingID
        case .photos: \Hike.communityPhotoContributionID
        }
    }

    /// The device-local note that the queue still has to be told.
    var marker: ReferenceWritableKeyPath<Hike, String?> {
        switch self {
        case .route: \Hike.unqueuedSubmissionID
        case .photos: \Hike.unqueuedPhotoSubmissionID
        }
    }

    /// The submission `hike` still owes a queue entry for, or `nil`.
    func pendingSubmissionID(of hike: Hike) -> String? {
        switch self {
        case .route: hike.pendingCommunityQueueing
        case .photos: hike.pendingCommunityPhotoQueueing
        }
    }

    /// The upload `hike` still owes a queue entry for, the route's first.
    static func unfinished(of hike: Hike) -> Self? {
        if Self.route.pendingSubmissionID(of: hike) != nil { return .route }
        if Self.photos.pendingSubmissionID(of: hike) != nil { return .photos }
        return nil
    }
}

@MainActor
enum CommunityUploadQueueing {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// Makes an upload and writes down what became of it.
    ///
    /// A submission that landed without its queue entry is recorded like a
    /// success and reported as ``CommunitySendOutcome/uploadedNotQueued(_:)``.
    /// Reported as a refusal it would be sent again, under a second name, and
    /// the first copy left outside the queue for good.
    ///
    /// - Parameters:
    ///   - photoIDs: The pictures whose files are in the upload.
    ///   - upload: The transport's call. Returns the submission's name.
    /// - Returns: ``CommunitySendOutcome/refused(_:)`` when the upload itself
    ///   failed, with nothing written on the hike.
    static func send(
        _ kind: CommunityUploadKind,
        photoIDs: [UUID],
        of hike: Hike,
        save: (ModelContext) throws -> Void,
        uploading upload: () async throws -> String
    ) async -> CommunitySendOutcome {
        let submissionID: String
        let queueingFailure: CommunityFailure?
        do {
            submissionID = try await upload()
            queueingFailure = nil
        } catch let unqueued as CommunityQueueingFailure {
            submissionID = unqueued.submissionID
            queueingFailure = unqueued.failure
            log(unqueued.failure, as: kind == .route
                ? "Shared a hike but could not queue it for review"
                : "Contributed photos but could not queue them for review")
        } catch {
            let failure = CommunityFailure(error)
            log(failure, as: kind == .route ? "Sharing a hike failed" : "Contributing photos failed")
            return .refused(failure)
        }
        return record(
            kind,
            submissionID: submissionID,
            photoIDs: photoIDs,
            queueingFailure: queueingFailure,
            on: hike,
            save: save
        )
    }

    /// Writes down that an upload reached the public database, in one commit.
    ///
    /// - Parameters:
    ///   - photoIDs: The pictures whose files left the device.
    ///   - queueingFailure: Why the review notice was not saved, or `nil` when
    ///     it was. Everything but the marker is recorded the same either way.
    ///   - hike: The hike the upload was made from, which may have been deleted
    ///     while the request was out.
    ///   - save: The commit seam. A failure is logged and not reported, because
    ///     the upload is real.
    private static func record(
        _ kind: CommunityUploadKind,
        submissionID: String,
        photoIDs: [UUID],
        queueingFailure: CommunityFailure?,
        on hike: Hike,
        save: (ModelContext) throws -> Void
    ) -> CommunitySendOutcome {
        let outcome: CommunitySendOutcome = queueingFailure.map { .uploadedNotQueued($0) } ?? .submitted
        // Only now that the upload landed: written first, a failed upload would
        // look like a successful one for good.
        guard hike.isAttached else { return outcome }
        hike[keyPath: kind.submission] = submissionID
        // The result is an answer about the submission the other column names.
        // Kept beside a new name it would say *published* of a copy no reviewer
        // has seen, and the check would never ask about the new one.
        hike[keyPath: kind.result] = nil
        setMarker(queueingFailure == nil ? nil : submissionID, of: kind, on: hike)
        // In the same commit, or the form would offer these pictures again as
        // new. When only the notice failed as well: they did leave the device.
        CommunityPublisher.markSent(photoIDs, on: hike)
        commit(hike, save: save, failureMessage: "Sent an upload but could not record it locally")
        return outcome
    }

    /// Puts an upload that landed but never reached the review queue in front
    /// of a reviewer, without uploading anything again.
    ///
    /// The order matters:
    ///
    /// 1. **Restore the mirrored column if only the marker survived.** They are
    ///    in two stores, and a commit across both is not atomic.
    /// 2. **Ask whether it was published after all.** A notice whose save was
    ///    never answered may have landed, and a second one would put a
    ///    published submission back in front of a reviewer.
    /// 3. **Save the notice**, which may be repeated
    ///    (``CommunityTransporting/queueForReview(submissionID:)``).
    ///
    /// - Returns: ``CommunitySendOutcome/submitted`` when there is nothing left
    ///   to do, ``CommunitySendOutcome/uploadedNotQueued(_:)`` when the notice
    ///   still could not be saved and the marker stays, and
    ///   ``CommunitySendOutcome/refused(_:)`` when the submission is no longer
    ///   there.
    static func finish(
        _ kind: CommunityUploadKind,
        hike: Hike,
        transport: any CommunityTransporting,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> CommunitySendOutcome {
        guard hike.isAttached else { return .refused(.noLongerAvailable) }
        guard let submissionID = kind.pendingSubmissionID(of: hike) else { return .submitted }

        if hike[keyPath: kind.submission] == nil {
            hike[keyPath: kind.submission] = submissionID
            commit(hike, save: save, failureMessage: "Restored an upload's name but could not record it locally")
        }

        await askWhetherSeen(kind, hike: hike, transport: transport, save: save)
        guard hike.isAttached else { return .refused(.noLongerAvailable) }
        // A result means that a reviewer was shown it, and another submission
        // means that this debt is superseded. Either way nothing is left to
        // send.
        guard kind.pendingSubmissionID(of: hike) == submissionID else {
            clearMarker(of: kind, for: submissionID, on: hike)
            commit(hike, save: save, failureMessage: "Settled an upload's queue entry but could not record it locally")
            return .submitted
        }

        do {
            try await queue(kind, submissionID: submissionID, through: transport)
        } catch {
            let failure = CommunityFailure(error)
            if failure == .noLongerAvailable {
                abandon(kind, submissionID: submissionID, on: hike, save: save)
                return .refused(failure)
            }
            logger.error("Could not queue an upload for review: \(failure.localizedDescription, privacy: .public)")
            return .uploadedNotQueued(failure)
        }

        // The hike may have been deleted while the request was out.
        guard hike.isAttached else { return .submitted }
        clearMarker(of: kind, for: submissionID, on: hike)
        commit(hike, save: save, failureMessage: "Queued an upload for review but could not record it locally")
        return .submitted
    }

    // MARK: - Steps

    /// Asks whether a reviewer got as far as acting on it, and lets the check
    /// write the answer down.
    private static func askWhetherSeen(
        _ kind: CommunityUploadKind,
        hike: Hike,
        transport: any CommunityTransporting,
        save: (ModelContext) throws -> Void
    ) async {
        switch kind {
        case .route: await CommunityPublicationCheck.refresh(hike, transport: transport, save: save)
        case .photos: await CommunityContributionCheck.refresh(hike, transport: transport, save: save)
        }
    }

    private static func queue(
        _ kind: CommunityUploadKind,
        submissionID: String,
        through transport: any CommunityTransporting
    ) async throws {
        switch kind {
        case .route: try await transport.queueForReview(submissionID: submissionID)
        case .photos: try await transport.queuePhotosForReview(submissionID: submissionID)
        }
    }

    /// Lets go of an upload whose submission is no longer there, after a
    /// decline or a takedown. The mirrored column goes with the marker, or it
    /// would read *waiting for review* about a record that is gone and refuse a
    /// fresh share.
    private static func abandon(
        _ kind: CommunityUploadKind,
        submissionID: String,
        on hike: Hike,
        save: (ModelContext) throws -> Void
    ) {
        guard hike.isAttached else { return }
        // Another device may have sent again while the request was out.
        if hike[keyPath: kind.submission] == submissionID {
            hike[keyPath: kind.submission] = nil
        }
        clearMarker(of: kind, for: submissionID, on: hike)
        commit(hike, save: save, failureMessage: "Dropped a vanished upload but could not record it locally")
    }

    // MARK: - The marker

    /// Writes the marker only when it would change, because the first write
    /// creates the device-local row, and clearing one that was never set would
    /// leave a row for every hike ever shared.
    private static func setMarker(_ value: String?, of kind: CommunityUploadKind, on hike: Hike) {
        guard hike[keyPath: kind.marker] != value else { return }
        hike[keyPath: kind.marker] = value
    }

    /// Clears the marker, but only if it is still this repair's: a newer one is
    /// another upload's debt.
    private static func clearMarker(
        of kind: CommunityUploadKind,
        for submissionID: String,
        on hike: Hike
    ) {
        guard hike[keyPath: kind.marker] == submissionID else { return }
        hike[keyPath: kind.marker] = nil
    }

    private static func commit(
        _ hike: Hike,
        save: (ModelContext) throws -> Void,
        failureMessage: String
    ) {
        guard let context = hike.modelContext else { return }
        do {
            try save(context)
        } catch {
            log(error, as: failureMessage)
        }
    }

    private static func log(_ error: any Error, as message: String) {
        logger.error("\(message, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }
}
