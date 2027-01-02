//
//  CommunityUploadQueueing.swift
//  OpenHikes
//
//  What this device writes down about an upload, and the repair for one the
//  review queue was never told about (see `CommunityQueueing.swift`).
//
//  **Its name is saved before it is sent** (``HikeLocalState/unansweredUpload``
//  and its photo twin), because an upload whose answer is lost, or that the app
//  is closed over, may have landed under a name nothing lists. No photograph is
//  marked sent until it is known to have landed.
//
//  One that landed is recorded in one commit, with the photograph stamps:
//
//  - **The mirrored submission column**, whether or not the queue heard: it is
//    the handle a hiker has on it. Never over another device's newer upload.
//  - **The mirrored result column**, cleared, because it answers about the
//    submission the other column named before.
//  - **The device-local marker** (``HikeLocalState/unqueuedSubmissionID`` and
//    its photo twin), set only when the notice failed. Not mirrored, because
//    this device owes that write.
//
//  ``CommunityUploadQueueing/finish(_:hike:transport:now:save:)`` asks whether
//  an unanswered upload landed, and sends the notice. It never uploads again.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// The columns of a hike each kind of upload uses.
extension CommunityUploadKind {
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

    /// The device-local name of an upload that nothing has answered for.
    var unanswered: ReferenceWritableKeyPath<Hike, UnansweredCommunityUpload?> {
        switch self {
        case .route: \Hike.unansweredUpload
        case .photos: \Hike.unansweredPhotoUpload
        }
    }

    /// The submission `hike` still has to finish sending, or `nil`.
    func pendingSubmissionID(of hike: Hike) -> String? {
        switch self {
        case .route: hike.pendingCommunityQueueing
        case .photos: hike.pendingCommunityPhotoQueueing
        }
    }

    /// The upload `hike` still has to finish sending, the route's first.
    static func unfinished(of hike: Hike) -> Self? {
        if Self.route.pendingSubmissionID(of: hike) != nil { return .route }
        if Self.photos.pendingSubmissionID(of: hike) != nil { return .photos }
        return nil
    }
}

@MainActor
enum CommunityUploadQueueing {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// How long after it was last sent an upload may still land: a minute, after
    /// which CloudKit gives up on a request.
    static let settleSeconds: TimeInterval = 60

    /// The uploads this launch is still waiting for, by name.
    private static var underWay: Set<String> = []

    /// Makes an upload and writes down what became of it.
    ///
    /// One that landed without its queue entry, or that may have landed, is
    /// ``CommunitySendOutcome/unfinished(_:)``. Reported as a refusal it would
    /// be sent again, under a second name, and the first copy left outside the
    /// queue for good.
    ///
    /// - Parameters:
    ///   - submissionID: The name the upload is saved under.
    ///   - photoIDs: The pictures whose files are in the upload.
    ///   - uploading: The transport's call. Returns the submission's name.
    /// - Returns: ``CommunitySendOutcome/refused(_:)`` when nothing was
    ///   uploaded or the upload is gone again, with nothing left on the hike.
    static func send(
        _ kind: CommunityUploadKind,
        submissionID: String,
        photoIDs: [UUID],
        of hike: Hike,
        save: (ModelContext) throws -> Void,
        uploading: () async throws -> String
    ) async -> CommunitySendOutcome {
        guard hike.isAttached, let context = hike.modelContext else { return .refused(.noLongerAvailable) }
        // Another upload's name may be the only handle on what it left up there.
        guard hike[keyPath: kind.unanswered] == nil else {
            return .unfinished(.unavailable("An earlier upload has not been answered for."))
        }
        let upload = UnansweredCommunityUpload(
            submissionID: submissionID,
            photoIDs: photoIDs,
            lastSentAt: .now,
            replacedSubmissionID: hike[keyPath: kind.submission]
        )
        hike[keyPath: kind.unanswered] = upload
        // Read back, because a write to this device's row is dropped when the
        // row cannot be fetched, and the save below would still succeed.
        guard hike[keyPath: kind.unanswered] == upload else {
            return .refused(.unavailable("The name of the upload could not be written down."))
        }
        do {
            try save(context)
        } catch {
            hike[keyPath: kind.unanswered] = nil
            log(error, as: "Could not save an upload's name, so nothing was sent")
            return .refused(.unavailable(error.localizedDescription))
        }
        // Another device's share can have arrived while the photographs were
        // prepared, and a hike is shared once.
        guard kind == .photos || hike[keyPath: kind.submission] == nil else {
            abandon(kind, submissionID: submissionID, on: hike, save: save)
            return .refused(.alreadyShared)
        }

        underWay.insert(submissionID)
        defer { underWay.remove(submissionID) }
        do {
            let landed = try await uploading()
            record(kind, upload, submissionID: landed, isQueued: true, on: hike, save: save)
            return .submitted
        } catch let unqueued as CommunityQueueingFailure where unqueued.failure != .uploadGone {
            log(unqueued.failure, as: kind == .route
                ? "Shared a hike but could not queue it for review"
                : "Contributed photos but could not queue them for review")
            record(kind, upload, submissionID: unqueued.submissionID, isQueued: false, on: hike, save: save)
            return .unfinished(unqueued.failure)
        } catch let unanswered as CommunityUnansweredUpload {
            // Without the name: whoever holds it can read the upload.
            log(unanswered.failure, as: "No answer to an upload, which may have landed")
            keepUnanswered(kind, upload, on: hike, save: save)
            return .unfinished(unanswered.failure)
        } catch {
            let failure = CommunityFailure(error)
            log(failure, as: kind == .route ? "Sharing a hike failed" : "Contributing photos failed")
            abandon(kind, submissionID: submissionID, on: hike, save: save)
            return .refused(failure)
        }
    }

    /// Writes down that an upload reached the public database.
    ///
    /// The hike's own columns go to disk first, and only then does this device
    /// let go of the name. They are in two stores, and one commit across both
    /// can land in one alone: cut short in between, the upload is still owed,
    /// and finishing it again settles that.
    ///
    /// - Parameters:
    ///   - upload: What this device wrote down before it was sent.
    ///   - submissionID: The name it landed under.
    ///   - isQueued: Whether the review notice was saved too. Everything but the
    ///     marker is recorded the same either way.
    ///   - hike: The hike the upload was made from, which may have been deleted
    ///     while the request was out.
    ///   - save: The commit seam. A failure is logged and not reported, because
    ///     the upload is real.
    private static func record(
        _ kind: CommunityUploadKind,
        _ upload: UnansweredCommunityUpload,
        submissionID: String,
        isQueued: Bool,
        on hike: Hike,
        save: (ModelContext) throws -> Void
    ) {
        // Only now that the upload landed: written first, a failed upload would
        // look like a successful one for good.
        guard hike.isAttached else { return }
        guard !isBesideAnother(kind, upload, submissionID: submissionID, on: hike) else {
            recordBesideAnother(kind, upload, submissionID: submissionID, isQueued: isQueued, on: hike, save: save)
            return
        }
        // The column can have this name already, from a commit that never reached
        // this device's own store.
        let current = hike[keyPath: kind.submission]
        let replaced = current == submissionID ? upload.replacedSubmissionID : current
        if kind == .photos, let replaced {
            CommunityPublisher.keepContribution(replaced, of: hike)
        }
        hike[keyPath: kind.submission] = submissionID
        // The result is an answer about the submission the other column names.
        // Kept beside a new name it would say *published* of a copy no reviewer
        // has seen, and the check would never ask about the new one.
        hike[keyPath: kind.result] = nil
        // In the same commit, or the form would offer these pictures again as
        // new. When only the notice failed as well: they did leave the device.
        CommunityPublisher.markSent(upload.photoIDs, by: submissionID, as: kind, on: hike, at: upload.lastSentAt)
        guard commit(hike, save: save, failureMessage: "Sent an upload but could not record it locally")
        else { return }
        hike[keyPath: kind.marker] = isQueued ? nil : submissionID
        hike[keyPath: kind.unanswered] = nil
        commit(hike, save: save, failureMessage: "Recorded an upload but not what is still owed for it")
    }

    /// Whether another device has put an upload of its own in the hike's columns
    /// since `upload` began.
    private static func isBesideAnother(
        _ kind: CommunityUploadKind,
        _ upload: UnansweredCommunityUpload,
        submissionID: String,
        on hike: Hike
    ) -> Bool {
        let current = hike[keyPath: kind.submission]
        return current != nil && current != submissionID && current != upload.replacedSubmissionID
    }

    /// ``record(_:_:submissionID:isQueued:on:save:)`` for an upload that landed
    /// beside another device's. The columns stay that one's: they may be all
    /// that says it is still owed a notice. This one's own notice stays owed
    /// under its unanswered name, because a marker only counts beside its column.
    private static func recordBesideAnother(
        _ kind: CommunityUploadKind,
        _ upload: UnansweredCommunityUpload,
        submissionID: String,
        isQueued: Bool,
        on hike: Hike,
        save: (ModelContext) throws -> Void
    ) {
        CommunityPublisher.markSent(upload.photoIDs, by: submissionID, as: kind, on: hike, at: upload.lastSentAt)
        // In two commits for the reason above.
        guard commit(hike, save: save, failureMessage: "Sent an upload but could not record it locally"), isQueued
        else { return }
        clearDebt(of: kind, for: upload.submissionID, on: hike)
        commit(hike, save: save, failureMessage: "Recorded an upload but not what is still owed for it")
    }

    /// Writes down that an upload's answer was lost. The photographs are not
    /// marked sent, because nobody knows whether they were.
    private static func keepUnanswered(
        _ kind: CommunityUploadKind,
        _ upload: UnansweredCommunityUpload,
        on hike: Hike,
        save: (ModelContext) throws -> Void
    ) {
        guard hike.isAttached else { return }
        var upload = upload
        upload.lastSentAt = .now
        hike[keyPath: kind.unanswered] = upload
        // For the hiker's other devices, which would offer to send it again. Not
        // over an earlier upload's name, which this one may never replace.
        if hike[keyPath: kind.submission] == nil {
            hike[keyPath: kind.submission] = upload.submissionID
        }
        commit(hike, save: save, failureMessage: "Could not record that an upload was not answered")
    }

    /// Puts an upload that never reached the review queue in front of a
    /// reviewer, without uploading anything again.
    ///
    /// The order matters:
    ///
    /// 1. **Ask whether an unanswered upload landed.** One that did is from there
    ///    on like any other whose notice is missing.
    /// 2. **Restore the mirrored column if only the marker survived.** They are
    ///    in two stores, and a commit across both is not atomic.
    /// 3. **Ask whether it was published after all.** A notice whose save was
    ///    never answered may have landed, and a second one would put a
    ///    published submission back in front of a reviewer.
    /// 4. **Save the notice**, which may be repeated
    ///    (``CommunityPublishing/queueForReview(_:submissionID:)``).
    ///
    /// - Returns: ``CommunitySendOutcome/submitted`` when there is nothing left
    ///   to do, ``CommunitySendOutcome/unfinished(_:)`` when there still is, and
    ///   ``CommunitySendOutcome/refused(_:)`` when the submission never landed
    ///   or is no longer there.
    static func finish(
        _ kind: CommunityUploadKind,
        hike: Hike,
        transport: any CommunityPublishing,
        now: Date = .now,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> CommunitySendOutcome {
        guard hike.isAttached else { return .refused(.noLongerAvailable) }
        if let submissionID = hike[keyPath: kind.unanswered]?.submissionID, let outcome = await settle(
            kind, submissionID: submissionID, hike: hike, transport: transport, now: now, save: save
        ) {
            return outcome
        }
        guard let submissionID = kind.pendingSubmissionID(of: hike) else { return .submitted }

        if hike[keyPath: kind.submission] == nil {
            hike[keyPath: kind.submission] = submissionID
            commit(hike, save: save, failureMessage: "Restored an upload's name but could not record it locally")
        }

        await CommunityUploadCheck.refresh(kind, of: hike, transport: transport, save: save)
        guard hike.isAttached else { return .refused(.noLongerAvailable) }
        // A result means that a reviewer was shown it, and another submission
        // means that this debt is superseded. Either way nothing is left to
        // send.
        guard kind.pendingSubmissionID(of: hike) == submissionID else {
            clearDebt(of: kind, for: submissionID, on: hike)
            commit(hike, save: save, failureMessage: "Settled an upload's queue entry but could not record it locally")
            return .submitted
        }
        return await sendNotice(kind, submissionID: submissionID, hike: hike, transport: transport, save: save)
    }

    // MARK: - Steps

    /// Asks the public database about an upload nothing answered for, and writes
    /// down what it says.
    ///
    /// - Returns: `nil` when the upload landed and only its notice is left, and
    ///   otherwise what came of finishing.
    private static func settle(
        _ kind: CommunityUploadKind,
        submissionID: String,
        hike: Hike,
        transport: any CommunityPublishing,
        now: Date,
        save: (ModelContext) throws -> Void
    ) async -> CommunitySendOutcome? {
        let hasLanded: Bool
        do {
            hasLanded = try await transport.holdsSubmission(submissionID)
        } catch {
            let failure = CommunityFailure(error)
            log(failure, as: "Could not ask whether an upload landed")
            return .unfinished(failure)
        }
        guard hike.isAttached else { return .refused(.noLongerAvailable) }
        // The upload can have been answered while the question was out.
        guard let upload = hike[keyPath: kind.unanswered], upload.submissionID == submissionID else { return nil }
        guard hasLanded else {
            // Not there yet is not *never*. By distance and not by order, or a
            // clock that was set back would hold the hike here until it caught up.
            guard !underWay.contains(submissionID),
                  abs(now.timeIntervalSince(upload.lastSentAt)) > settleSeconds
            else { return .unfinished(.unavailable("The upload may still be on its way.")) }
            abandon(kind, submissionID: submissionID, on: hike, save: save)
            return .refused(.uploadNeverArrived)
        }
        let isBeside = isBesideAnother(kind, upload, submissionID: submissionID, on: hike)
        record(kind, upload, submissionID: submissionID, isQueued: false, on: hike, save: save)
        guard isBeside else { return nil }
        return await finishBesideAnother(kind, upload, hike: hike, transport: transport, save: save)
    }

    /// Finishes an upload recorded beside another device's
    /// (``recordBesideAnother(_:_:submissionID:isQueued:on:save:)``). It still
    /// goes to a reviewer, or nobody would ever see it.
    private static func finishBesideAnother(
        _ kind: CommunityUploadKind,
        _ upload: UnansweredCommunityUpload,
        hike: Hike,
        transport: any CommunityPublishing,
        save: (ModelContext) throws -> Void
    ) async -> CommunitySendOutcome {
        // Asked by name, because the check reads the columns.
        let resultID = try? await transport.publishedRecord(of: kind, submissionID: upload.submissionID)
        guard hike.isAttached else { return .refused(.noLongerAvailable) }
        guard resultID == nil else {
            clearDebt(of: kind, for: upload.submissionID, on: hike)
            commit(hike, save: save, failureMessage: "Settled an upload's queue entry but could not record it locally")
            return .submitted
        }
        return await sendNotice(kind, submissionID: upload.submissionID, hike: hike, transport: transport, save: save)
    }

    /// Saves the notice, and writes down that nothing is owed for the upload any
    /// more, or that it is gone.
    private static func sendNotice(
        _ kind: CommunityUploadKind,
        submissionID: String,
        hike: Hike,
        transport: any CommunityPublishing,
        save: (ModelContext) throws -> Void
    ) async -> CommunitySendOutcome {
        do {
            try await transport.queueForReview(kind, submissionID: submissionID)
        } catch {
            let failure = CommunityFailure(error)
            if failure == .uploadGone {
                abandon(kind, submissionID: submissionID, on: hike, save: save)
                // Another device's copy stays, and a hike with one cannot be
                // sent again. Photographs can.
                let isSharedElsewhere = kind == .route && hike.isAttached && hike.communitySubmissionID != nil
                return .refused(isSharedElsewhere ? .alreadyShared : failure)
            }
            log(failure, as: "Could not queue an upload for review")
            return .unfinished(failure)
        }

        // The hike may have been deleted while the request was out.
        guard hike.isAttached else { return .submitted }
        clearDebt(of: kind, for: submissionID, on: hike)
        commit(hike, save: save, failureMessage: "Queued an upload for review but could not record it locally")
        return .submitted
    }

    /// Lets go of an upload whose submission is not there: it never landed, or
    /// was declined or taken down. The mirrored column goes with this device's
    /// own notes, or it would read *waiting for review* about a record that is
    /// gone and refuse a fresh share. So do the marks of its photographs, or the
    /// form would leave out what it has just said can be sent again.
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
        CommunityPublisher.unmarkSent(by: submissionID, on: hike)
        clearDebt(of: kind, for: submissionID, on: hike)
        commit(hike, save: save, failureMessage: "Dropped a vanished upload but could not record it locally")
    }

    // MARK: - What this device owes

    /// Clears the marker and the unanswered name, but only where they are this
    /// upload's: a newer one is another upload's debt.
    private static func clearDebt(
        of kind: CommunityUploadKind,
        for submissionID: String,
        on hike: Hike
    ) {
        if hike[keyPath: kind.marker] == submissionID { hike[keyPath: kind.marker] = nil }
        if hike[keyPath: kind.unanswered]?.submissionID == submissionID { hike[keyPath: kind.unanswered] = nil }
    }

    /// - Returns: Whether it was saved.
    @discardableResult private static func commit(
        _ hike: Hike,
        save: (ModelContext) throws -> Void,
        failureMessage: String
    ) -> Bool {
        guard let context = hike.modelContext else { return false }
        do {
            try save(context)
            return true
        } catch {
            log(error, as: failureMessage)
            return false
        }
    }

    private static func log(_ error: any Error, as message: String) {
        logger.error("\(message, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }
}
