//
//  CommunityTransport.swift
//  OpenHikes
//
//  The seam between the community feature and its backends, and the few
//  sentences a failure may say. A suite never reaches the real one (*Rules that
//  hold it up* in `AGENTS.md`).
//
//  Every requirement is `@concurrent`, or a conformance that blocks would block
//  the main actor its callers are on (*Concurrency*).
//

import CoreLocation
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
    /// ``MergedCommunityTransport/takeDown(_:)`` throws it for a curated
    /// listing too, which has no submission to delete.
    case notPermitted
    /// No Apple Account on the device, or iCloud is off for it. Raised by a
    /// write, and by the review queue, the one read that needs an account.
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
            String(localized: "This hike isn’t available any more.")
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
            To replace it, ask for its removal, then share the corrected walk once it’s been taken down.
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

/// What the community feature needs from a backend.
///
/// The reviewer's methods are here for everybody to call: what stops anyone
/// else is the server's grant (``CommunitySchema``), which answers
/// ``CommunityFailure/notPermitted``.
///
/// The list queries take the blocked authors
/// (``CommunityListing/blockableAuthorID``), because `limit` is a budget and
/// only the conformance can read another page (``CommunityPageBudget``).
/// Filtering the answer alone would draw an empty list over a page of one
/// blocked author's hikes.
nonisolated protocol CommunityTransporting: Sendable {
    /// Uploads `draft` under ``CommunitySubmissionDraft/submissionID``, puts it
    /// in the reviewer's queue and returns that name. The name says the hike was
    /// sent, never that anybody can see it.
    ///
    /// Two errors mean that a second upload could leave two copies:
    /// ``CommunityQueueingFailure`` when only the queueing failed, repaired by
    /// ``queueForReview(submissionID:)``, and ``CommunityUnansweredUpload`` when
    /// nobody knows whether the upload landed, which
    /// ``holdsSubmission(_:)`` can say later. After any other, nothing was
    /// uploaded.
    @concurrent
    func submit(_ draft: CommunitySubmissionDraft) async throws -> String

    /// Queues a hike submission that was uploaded and never reached the
    /// reviewer's queue.
    ///
    /// Repeatable: a submission already queued is a success and is queued once.
    /// Throws ``CommunityFailure/uploadGone`` when no submission has that name
    /// any more.
    @concurrent
    func queueForReview(submissionID: String) async throws

    /// The listing published from `submissionID`, or `nil` if there is none. A
    /// `nil` is never "rejected": a reviewer who declined and one who has not
    /// looked leave the same absence (``CommunityUploadCheck``).
    ///
    /// Needs ``CommunitySchema/Listing/submission`` QUERYABLE.
    @concurrent
    func publication(of submissionID: String) async throws -> CommunityListing?

    /// Whether the server still holds the hike or the photographs uploaded as
    /// `submissionID`, or anything published from them.
    ///
    /// `false` only when the server said that each of those records does not
    /// exist. Every other answer throws, because a hiker may forget the upload
    /// on a `false` (``CommunityWaitingCheck``).
    @concurrent
    func holdsSubmission(_ submissionID: String) async throws -> Bool

    /// Published hikes that start within `area`'s radius of its center, nearest
    /// first, and, when `scope` asks, the curated routes in the part of the map
    /// `area` saw.
    ///
    /// A curated half that failed is reported beside the rows and not thrown
    /// (``CommunityNearbyAnswer``).
    ///
    /// `firstHalf` is handed whichever source lands first with rows, while the
    /// other is still being asked: CloudKit answers in under a second, and
    /// Overpass can queue a request for half a minute. The returned answer
    /// replaces it and is what ends the request.
    ///
    /// It is called at most once, and never with nothing: an empty half would
    /// draw *No community hikes here* over an area still being asked about.
    /// Trails still waiting for their lines do not go up early, and a
    /// conformance with one source never calls it. After it, only a
    /// cancellation is thrown.
    @concurrent
    func listings(
        near area: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>,
        scope: CommunityNearbyScope,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer

    /// Published hikes whose title matches `query`, newest first, then curated
    /// routes by name around `area`, the part of the map on screen, or `nil`
    /// before the map has reported one. CloudKit is asked by title alone,
    /// wherever the hike is.
    ///
    /// `firstHalf` is ``listings(near:limit:excluding:scope:firstHalf:)``'s.
    /// The curated half is ``CuratedTrailOutcome/partial(_:)`` when a square
    /// could not be read, so the same text may be asked again.
    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer

    /// The coarse shape of each listing's route, by ``CommunityListing/id``, in
    /// one request for the whole page.
    ///
    /// Partial by contract: a listing is missing when its submission has no
    /// outline or could not be read, and its pin still stands. Only a failure
    /// of the whole request throws.
    @concurrent
    func outlines(
        for listings: [CommunityListing]
    ) async throws -> [String: [RouteCoordinate]]

    /// The route and photographs behind a listing, downloaded into `directory`,
    /// which the caller owns and deletes. Needs no account.
    @concurrent
    func detail(
        for listing: CommunityListing,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail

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
    /// A notice whose submission is missing or already published is left out,
    /// and the read pages past it: the ceiling is on entries a reviewer can act
    /// on, not on notices.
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

    /// Rewrites `pending`'s submission so it carries only `kept`, deleting
    /// every other photograph on it.
    ///
    /// A photograph has to come off the record: one only left out of the
    /// listing can still be fetched through the submission the listing names.
    /// CloudKit cannot drop one element of an asset field, so the kept ones are
    /// sent again.
    ///
    /// **Call this before ``publish(_:)``, never after.** Until a listing
    /// exists nobody but a reviewer can reach the submission. The other order
    /// edits a record people are already reading.
    ///
    /// Only the two photo fields are written. This is the one exception to a
    /// submission being write-once (``CommunitySchema``).
    ///
    /// - Parameters:
    ///   - kept: The photographs to keep, in the order they should end up in.
    ///     Empty takes both fields off the record.
    ///   - staging: A directory the caller owns and deletes, for the rewritten
    ///     pins file.
    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        of pending: CommunityPendingSubmission,
        staging: URL
    ) async throws

    /// Publishes `pending`, making it visible to everybody, and takes it out of
    /// the queue.
    ///
    /// It writes what is on `pending`, a reviewer's corrections included, and
    /// reads nothing back off the submission: what was reviewed is what is
    /// published.
    ///
    /// The listing is saved before the notice is deleted, so a failure between
    /// the two leaves the hike in the queue and not lost from both places.
    ///
    /// Repeatable: an attempt whose answer was lost left a listing, and the
    /// next one updates its title and photograph count and makes no second.
    @concurrent
    func publish(_ pending: CommunityPendingSubmission) async throws -> CommunityListing

    /// Deletes `pending`'s submission and its notice, publishing nothing, and
    /// first any listing a failed ``publish(_:)`` left behind.
    ///
    /// A decline leaves no record, as the privacy policy and the terms say. The
    /// submission has to go now, because nothing lists submissions: one left
    /// behind would be a stranger's photographs and route in a public database
    /// with nobody able to find them.
    @concurrent
    func decline(_ pending: CommunityPendingSubmission) async throws

    /// Unlists a published hike and deletes the submission behind it, for a
    /// takedown request. The submission is not kept, for the reason
    /// ``decline(_:)`` gives.
    ///
    /// The listing goes first, and it may be repeated: see
    /// ``CloudKitCommunityTransport/takeDown(published:submission:describing:deleting:)``.
    ///
    /// - Returns: ``CommunityTakedownOutcome/complete`` when both records are
    ///   gone, and ``CommunityTakedownOutcome/unlisted(cleanupFailure:)`` when
    ///   the hike is unlisted but its submission could not be deleted.
    /// - Throws: Only when nothing was removed by this call, so the hike is
    ///   still published.
    @concurrent
    func takeDown(_ listing: CommunityListing) async throws -> CommunityTakedownOutcome

    // MARK: - Photographs offered to a hike that already exists

    /// Uploads `draft`, queues it and returns the photo submission's record
    /// name, on ``submit(_:)``'s terms, its errors included.
    @concurrent
    func submitPhotos(_ draft: CommunityPhotoDraft) async throws -> String

    /// ``queueForReview(submissionID:)`` for contributed photographs, and as
    /// repeatable.
    @concurrent
    func queuePhotosForReview(submissionID: String) async throws

    /// The record name of the contribution published from `photoSubmissionID`,
    /// or `nil` if there is none, which is never "declined", as in
    /// ``publication(of:)``.
    ///
    /// Needs ``CommunitySchema/Contribution/photoSubmission`` QUERYABLE.
    /// Without it every contributed set reads as *waiting for review* for good.
    @concurrent
    func contribution(of photoSubmissionID: String) async throws -> String?

    /// Every published set of photographs on the hike `listingID` names,
    /// downloaded into `directory`, oldest first. The caller owns and deletes
    /// `directory`. Asked when a hike opens, never for a list.
    ///
    /// `listingID` is a ``CommunityIdentity``. CloudKit is asked for a curated
    /// route's too, which has no record here and can still have photographs.
    ///
    /// - Parameter excluding: Blocked authors, by
    ///   ``CommunitySchema/Contribution/authorID``. Their sets must not be
    ///   downloaded. The field has no index, so a conformance filters after the
    ///   query and reads another page when one went on blocked sets
    ///   (``CommunityPageBudget``).
    @concurrent
    func contributedPhotos(
        for listingID: String,
        excluding: Set<String>,
        downloadingInto directory: URL
    ) async throws -> [CommunityPhotoContribution]

    /// The photographs behind a pending contribution, downloaded into
    /// `directory`, by record name and never by a query.
    @concurrent
    func photos(
        ofPending pending: CommunityPendingPhotos,
        downloadingInto directory: URL
    ) async throws -> CommunityPhotoContribution

    /// ``keepOnlyPhotos(_:of:staging:)`` for contributed photographs, on the
    /// same terms: call it before ``publishPhotos(_:)``, never after.
    ///
    /// The photographs are the whole submission here, so leaving them all out
    /// is a decline, and the caller declines instead.
    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        ofPending pending: CommunityPendingPhotos,
        staging: URL
    ) async throws

    /// Publishes `pending`, putting its photographs on the hike it names, and
    /// takes it out of the queue. As repeatable as ``publish(_:)``, and it too
    /// reads nothing back off the submission.
    ///
    /// The listing is not touched: ``CommunitySchema/Listing/photoCount``
    /// counts the author's own photographs.
    @concurrent
    func publishPhotos(_ pending: CommunityPendingPhotos) async throws -> CommunityPhotoContribution

    /// Deletes `pending`'s submission and its notice, publishing nothing, for
    /// the reason ``decline(_:)`` does. A published set a failed
    /// ``publishPhotos(_:)`` left behind goes first.
    @concurrent
    func declinePhotos(_ pending: CommunityPendingPhotos) async throws

    /// Unlists a published set of photographs and deletes the submission behind
    /// it, the published record first, as repeatable as ``takeDown(_:)``. The
    /// hike and its own photographs are not touched.
    ///
    /// - Returns: ``CommunityTakedownOutcome/complete`` when both records are
    ///   gone, and ``CommunityTakedownOutcome/unlisted(cleanupFailure:)`` when
    ///   the photographs are off the hike but the submission could not be
    ///   deleted.
    /// - Throws: Only when nothing was removed by this call, so the photographs
    ///   are still published.
    @concurrent
    func takeDownPhotos(_ contribution: CommunityPhotoAttribution) async throws -> CommunityTakedownOutcome

    /// Openly licensed photographs from Wikimedia Commons taken along `route`,
    /// downloaded into `directory`, for a curated route, and none for anything
    /// else. The route and the published photographs never wait for them.
    ///
    /// `progress` hears how many were picked and each one as it lands, in order
    /// and before the answer
    /// (``CommonsPhotoSourcing/photos(along:downloadingInto:progress:)``).
    @concurrent
    func commonsPhotos(
        for listing: CommunityListing,
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress: @Sendable (CommonsRouteProgress) async -> Void
    ) async throws -> [CommonsPhoto]

    /// `route`, a curated listing's line, with the heights OpenStreetMap does
    /// not carry, or as it came when there are none to add.
    ///
    /// Asked after ``detail(for:downloadingInto:)`` and not inside it: on a
    /// poor connection it can run for its whole budget, and the line on the map
    /// needs none of it. A hike saved before the heights land gets them when it
    /// is next opened (``HikeElevationFill``).
    @concurrent
    func filledHeights(of route: [RouteCoordinate], for listing: CommunityListing) async -> [RouteCoordinate]
}

nonisolated extension CommunityTransporting {
    /// No curated routes, so no photographs of them.
    @concurrent
    func commonsPhotos(
        for listing: CommunityListing,
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress _: @Sendable (CommonsRouteProgress) async -> Void
    ) async -> [CommonsPhoto] {
        []
    }

    /// No curated routes, so no heights to add to one.
    @concurrent
    func filledHeights(of route: [RouteCoordinate], for listing: CommunityListing) async -> [RouteCoordinate] {
        route
    }
}
