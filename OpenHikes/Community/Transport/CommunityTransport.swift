//
//  CommunityTransport.swift
//  OpenHikes
//
//  The seam between the community feature and its backends, in the half that
//  browses (``CommunityReading``) and the half that publishes
//  (``CommunityPublishing``), and the few sentences a failure may say. A suite
//  never reaches the real one (*Rules that hold it up* in `AGENTS.md`).
//
//  Every requirement is `@concurrent`, or a conformance that blocks would block
//  the main actor its callers are on (*Concurrency*).
//

import Foundation
import OpenHikesData

/// Why a community request did not do what was asked.
///
/// A case is a different thing to say to the hiker, not a different thing that
/// went wrong. Anything without its own is ``unavailable``.
nonisolated enum CommunityFailure: LocalizedError, Equatable, Sendable {
    /// The hike already has a submission, waiting for review or published.
    /// Reached when a share mirrored in from another device lands while the
    /// form is open. A submission cannot be replaced, so a corrected copy needs
    /// a removal request first.
    case alreadyShared
    /// A published hike could not be found any more: a list is a snapshot, and
    /// a reviewer can take a hike down while it is on screen.
    case noLongerAvailable
    /// No photograph this device can send. A photograph added on another device
    /// counts as none here (*Settled decisions* in `AGENTS.md`).
    case noPhotosToShare
    /// The hike is not this hiker's to publish, is too short, or retraces one
    /// they have sent. Nothing was attempted.
    case notEligible(CommunityPublishingEligibility.Reason)
    /// The hike has nothing worth publishing — no route.
    case nothingToShare
    /// The server refused a reviewer's action or the queue, because this
    /// account is not in the `reviewer` role in this environment.
    ///
    /// ``CloudKitCommunityTransport/takeDown(_:published:submissionID:)`` throws
    /// it for a curated route's id too, which names nothing published.
    case notPermitted
    /// No Apple Account on the device, or one with iCloud off or restricted.
    /// Raised by a write, and by the review queue, the one read that needs an
    /// account.
    case notSignedIn
    /// ``noLongerAvailable`` where it is a submission that is not there
    /// (``aboutSubmission``).
    case submissionGone
    /// Everything else, with the diagnostic kept for the log.
    case unavailable(String)
    /// The request could not reach iCloud. Retrying later is the answer.
    case unreachable
    /// An upload that did land was gone when its notice was saved: declined, or
    /// deleted by a reviewer.
    case uploadGone
    /// An upload whose answer was lost turned out never to have landed. Said
    /// apart from the rest, because now it can be sent again.
    case uploadNeverArrived

    var errorDescription: String? {
        switch self {
        case .alreadyShared:
            String(localized: "You’ve already shared this hike.")
        case .notSignedIn:
            String(localized: "Sharing a hike needs an Apple Account.")
        case .unreachable:
            String(localized: "Couldn’t reach iCloud.")
        case .notEligible(let reason):
            reason.title
        case .noPhotosToShare:
            String(localized: "There are no photos to add.")
        case .nothingToShare:
            String(localized: "This hike has no route to share.")
        case .notPermitted:
            String(localized: "This account can’t review submissions.")
        case .noLongerAvailable:
            String(localized: "This hike isn’t available anymore.")
        case .submissionGone:
            String(localized: "This submission can’t be opened.")
        case .uploadGone:
            String(localized: "What you sent is no longer there.")
        case .uploadNeverArrived:
            String(localized: "The upload didn’t arrive.")
        case .unavailable:
            String(localized: "Something went wrong.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .alreadyShared:
            String(localized: """
            To replace it, ask for its removal, then share the corrected hike once it’s been taken down.
            """)
        case .notSignedIn:
            String(
                localized: "Sign in to iCloud in Settings, then try again. Browsing community hikes works without one."
            )
        case .unreachable:
            String(localized: "Check your connection and try again.")
        case .notEligible(let reason):
            reason.explanation()
        case .noPhotosToShare:
            String(localized: """
            Add photos to this hike first. Photos added on another device can only be \
            shared from that device.
            """)
        case .nothingToShare:
            String(localized: "Record or import a route first.")
        case .notPermitted:
            String(
                localized: "Its reviewer role may have been changed. Check the CloudKit Console for this environment."
            )
        case .noLongerAvailable:
            String(localized: """
            It may have been taken down. In Community, tap Search this area on the map to refresh the list.
            """)
        case .submissionGone:
            String(localized: "It may have been removed already.")
        case .uploadGone:
            String(localized: "It may have been declined. You can send it again.")
        case .uploadNeverArrived:
            String(localized: "Nothing was shared, so you can send it again.")
        case .unavailable:
            String(localized: "Try again in a moment.")
        }
    }
}

nonisolated extension CommunityFailure {
    /// `error` as something a screen can say. The failure inside a
    /// ``CommunityQueueingFailure`` or a ``CommunityUnansweredUpload`` is
    /// unwrapped, and anything that is not a community failure is
    /// ``unavailable(_:)`` with its description.
    init(_ error: any Error) {
        switch error {
        case let failure as CommunityFailure:
            self = failure
        case let queueing as CommunityQueueingFailure:
            self = queueing.failure
        case let unanswered as CommunityUnansweredUpload:
            self = unanswered.failure
        default:
            self = .unavailable(error.localizedDescription)
        }
    }

    /// The failure as a reviewer is told it about a submission. The words of
    /// ``noLongerAvailable`` are about a published hike and the community list,
    /// and refreshing that list does not read the review queue again.
    var aboutSubmission: Self { self == .noLongerAvailable ? .submissionGone : self }
}

/// A launch's community backend. One value for both halves, so that a launch
/// that must not reach the public database has neither
/// (``OpenHikesModel/makeCommunityTransport(retryDeadline:)``).
nonisolated struct CommunityTransport: Sendable {
    let reading: any CommunityReading
    let publishing: any CommunityPublishing
}

/// What sending a hike or photographs, and reviewing them, needs from a
/// backend.
///
/// These calls delete and write what they are given a name for, so the name is
/// that of a submission, of its notice or of the record published from it. A
/// curated route has none of them (``CommunityListing/submissionID``). Its
/// identity goes along only as a value, in photographs offered to it
/// (``CommunityPhotoTarget``).
///
/// The reviewer's methods are here for everybody to call: what stops anyone
/// else is the server's grant (``CommunitySchema``), which answers
/// ``CommunityFailure/notPermitted``.
nonisolated protocol CommunityPublishing: Sendable {
    /// Uploads `draft` under ``CommunitySubmissionDraft/submissionID``, puts it
    /// in the reviewer's queue and returns that name. The name says the hike was
    /// sent, never that anybody can see it.
    ///
    /// Two errors mean that a second upload could leave two copies:
    /// ``CommunityQueueingFailure`` when only the queueing failed, repaired by
    /// ``queueForReview(_:submissionID:)``, and ``CommunityUnansweredUpload`` when
    /// nobody knows whether the upload landed, which
    /// ``holdsSubmission(_:)`` can say later. After any other, nothing was
    /// uploaded.
    @concurrent
    func submit(_ draft: CommunitySubmissionDraft) async throws -> String

    /// Queues a submission that was uploaded and never reached the reviewer's
    /// queue.
    ///
    /// Repeatable: a submission already queued is a success and is queued once.
    /// Throws ``CommunityFailure/uploadGone`` when no submission has that name
    /// any more.
    @concurrent
    func queueForReview(_ kind: CommunityUploadKind, submissionID: String) async throws

    /// The name of the record published from `submissionID`, or `nil` if there
    /// is none, or if it is a hike's listing that cannot be read, which is in
    /// nobody's list. A `nil` is never "rejected": a reviewer who declined and
    /// one who has not looked leave the same absence (``CommunityUploadCheck``).
    ///
    /// Needs ``CommunityUploadKind/backReference`` QUERYABLE. Without it every
    /// upload of that kind reads as *waiting for review* for good.
    @concurrent
    func publishedRecord(of kind: CommunityUploadKind, submissionID: String) async throws -> String?

    /// Whether the server still holds the hike or the photographs uploaded as
    /// `submissionID`, or anything published from them.
    ///
    /// `false` only when the server said that each of those records does not
    /// exist. Every other answer throws, because a hiker may forget the upload
    /// on a `false` (``CommunityWaitingCheck``).
    @concurrent
    func holdsSubmission(_ submissionID: String) async throws -> Bool

    // MARK: - Reviewing

    /// Everything nobody has published or declined yet, oldest first: hikes and
    /// contributed photographs, from one query.
    ///
    /// **Asking is the permission check.** The server lets only the `reviewer`
    /// role read the queue, and the refusal is thrown
    /// (``CommunityFailure/notPermitted``, or ``CommunityFailure/notSignedIn``
    /// without an account), never flattened into an empty queue. Nothing about
    /// being a reviewer is stored.
    ///
    /// A notice whose submission is missing or already published, or that names
    /// something else, is left out, and the read pages past it. Several for one
    /// submission are one entry: the ceiling is on entries a reviewer can act
    /// on, not on notices. An answer that stopped short, or that left out an
    /// upload because nobody could say whether it is published, says so
    /// (``CommunityReviewBatch/mayHaveMore``).
    @concurrent
    func reviewQueue() async throws -> CommunityReviewBatch

    /// The route and photographs behind a pending submission, downloaded into
    /// `directory`, by record name and never by a query. The listing it comes
    /// back with is ``CommunityPendingSubmission/prospectiveListing``, which
    /// does not exist yet.
    @concurrent
    func detail(
        ofPending pending: CommunityPendingSubmission,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail

    /// Rewrites a submission so it carries only `kept`, deleting every other
    /// photograph on it.
    ///
    /// A photograph has to come off the record: one only left out of the
    /// listing can still be fetched through the submission the listing names.
    /// CloudKit cannot drop one element of an asset field, so the kept ones are
    /// sent again.
    ///
    /// **Call this before ``publish(_:reviewed:)`` or ``publishPhotos(_:)``,
    /// never after.** Until a published record exists nobody but a reviewer can reach
    /// the submission. The other order edits a record people are already
    /// reading.
    ///
    /// Only the two photo fields are written. This and the outline
    /// ``publish(_:reviewed:)`` writes are the exceptions to a submission being
    /// write-once (``CommunitySchema``).
    ///
    /// - Parameters:
    ///   - kept: The photographs to keep, in the order they should end up in.
    ///     Empty takes both fields off the record. Contributed photographs are
    ///     their whole submission, so there the caller declines instead.
    ///   - staging: A directory the caller owns and deletes, for the rewritten
    ///     pins file.
    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        of kind: CommunityUploadKind,
        submissionID: String,
        staging: URL
    ) async throws

    /// Publishes `pending`, making it visible to everybody, and takes it out of
    /// the queue.
    ///
    /// What was reviewed is what is published. The words are `pending`'s, a
    /// reviewer's corrections included. The start, the length and the
    /// outline come from `route`, and an outline on the submission that is not
    /// this route's is replaced. A submission another reviewer has deleted
    /// throws ``CommunityFailure/noLongerAvailable``, and nothing is saved.
    ///
    /// The listing is saved before the notice is deleted, so a failure between
    /// the two leaves the hike in the queue and not lost from both places.
    ///
    /// Repeatable: an attempt whose answer was lost left a listing, and the
    /// next one corrects it and makes no second.
    ///
    /// - Parameter route: The one ``detail(ofPending:downloadingInto:)`` gave
    ///   the reviewer.
    @concurrent
    func publish(_ pending: CommunityPendingSubmission, reviewed route: [RouteCoordinate]) async throws

    /// Deletes a submission and its notice, publishing nothing, and first any
    /// published record a failed ``publish(_:reviewed:)`` or ``publishPhotos(_:)``
    /// left behind.
    ///
    /// A decline leaves no record, as the privacy policy and the terms say. The
    /// submission has to go now, because nothing lists submissions: one left
    /// behind would be a stranger's photographs and route in a public database
    /// with nobody able to find them.
    ///
    /// Repeatable: a submission that is already gone counts as declined, after
    /// an attempt whose answer was lost or by another reviewer.
    @concurrent
    func decline(_ kind: CommunityUploadKind, submissionID: String) async throws

    /// Unlists a published hike or a published set of photographs and deletes
    /// the submission behind it, for a takedown request. The submission is not
    /// kept, for the reason ``decline(_:submissionID:)`` gives. Taking
    /// photographs down leaves the hike they were added to alone.
    ///
    /// The published record goes first, and it may be repeated: see
    /// ``CloudKitCommunityTransport/takeDown(_:published:submissionID:)``.
    ///
    /// - Parameter publishedID: The published record's name, which an earlier
    ///   build did not derive from the submission's
    ///   (``CommunitySchema/Listing/recordName(forSubmission:)``).
    /// - Returns: ``CommunityTakedownOutcome/complete`` when both records are
    ///   gone, and ``CommunityTakedownOutcome/unlisted(cleanupFailure:)`` when
    ///   it is unlisted but its submission could not be deleted.
    /// - Throws: Only when nothing was removed by this call, so it is still
    ///   published.
    @concurrent
    func takeDown(
        _ kind: CommunityUploadKind,
        published publishedID: String,
        submissionID: String
    ) async throws -> CommunityTakedownOutcome

    // MARK: - Photographs offered to a hike that already exists

    /// Uploads `draft`, queues it and returns the photo submission's record
    /// name, on ``submit(_:)``'s terms, its errors included.
    @concurrent
    func submitPhotos(_ draft: CommunityPhotoDraft) async throws -> String

    /// The photographs behind a pending contribution, downloaded into
    /// `directory`, by record name and never by a query.
    @concurrent
    func photos(
        ofPending pending: CommunityPendingPhotos,
        downloadingInto directory: URL
    ) async throws -> CommunityPhotoContribution

    /// Publishes `pending`, putting its photographs on the hike it names, and
    /// takes it out of the queue, on ``publish(_:reviewed:)``'s terms.
    ///
    /// The listing is not touched: ``CommunitySchema/Listing/photoCount``
    /// counts the author's own photographs.
    @concurrent
    func publishPhotos(_ pending: CommunityPendingPhotos) async throws
}
