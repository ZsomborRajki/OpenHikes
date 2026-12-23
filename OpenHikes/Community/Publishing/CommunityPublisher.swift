//
//  CommunityPublisher.swift
//  OpenHikes
//
//  Turning a hike the hiker owns into a submission somebody may one day review.
//
//  - **Everything is read off the `@Model` before the first suspension.** Read
//    after one, a row deleted during the upload is a crash and not a failure.
//  - **Everything the attempt writes goes in one directory** that is made here
//    and deleted here on every exit (``CommunityStaging``).
//  - **``Hike/communitySubmissionID`` is written only once the upload has
//    landed**, or a failed share would look sent for good. It is then written
//    whether or not the queueing worked (see `CommunityQueueing.swift`).
//  - **The photographs are re-encoded**, which strips the camera's data and the
//    original location.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import SwiftData

/// Everything about a hike that is read off the `@Model` before any suspension,
/// as one value that can cross to the encoding.
nonisolated struct SharedHikeDetails: Sendable {
    var hikeID: UUID
    var title: String
    var authorName: String
    var trackDescription: String?
    var hikeDate: Date
    var distanceMeters: Double
    var route: [RouteCoordinate]
    /// Every place marked along the route. Put in walking order off the main
    /// actor, because that projects every place onto every segment.
    var places: [TrailPlace] = []
}

nonisolated enum CommunityPublisher {
    /// Longest edge of a published photograph, in pixels: sharper than a
    /// phone's screen, and a fraction of the quota a capture would use.
    static let photoMaxPixelSize = 1600
    static let photoQuality = 0.7
    /// How many photographs one shared hike may carry. It bounds the public
    /// database's quota, which this app pays for, and the download of everybody
    /// who opens the hike.
    ///
    /// **This is the number to bring down first** if that quota becomes a cost:
    /// it changes what new uploads carry and nothing already published. A full
    /// set is about twelve megabytes. What has to change with it outside the
    /// app is in *Rules that hold it up* in `AGENTS.md`.
    static let maximumPhotos = 36

    /// Shares `hike`, waiting for CloudKit to accept it.
    ///
    /// A refusal means nothing was uploaded, so trying again is safe. An upload
    /// that was not queued is ``CommunitySendOutcome/uploadedNotQueued(_:)``,
    /// and ``CommunityUploadQueueing/finish(_:hike:transport:save:)`` repairs
    /// it.
    ///
    /// - Parameter authorName: What to publish it under, in the hiker's own
    ///   words.
    /// - Parameter save: The commit seam, so that a suite can refuse it.
    /// - Parameter excludingPhotos: The photographs the hiker struck off, by
    ///   id.
    /// - Parameter line: `hike`'s line, as the form read it. `nil` decodes the
    ///   hike's own on the main actor.
    @MainActor
    static func share(
        _ hike: Hike,
        authorName: String,
        transport: any CommunityTransporting,
        excludingPhotos excluded: Set<UUID> = [],
        store: HikePhotoStore = .shared,
        line: SelectedLine.Line? = nil,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> CommunitySendOutcome {
        // From the same read as the line, which can have seen a later save than
        // the hike here.
        let route = line?.route ?? hike.route
        let distanceMeters = line?.distanceMeters ?? hike.distanceMeters
        guard route.count >= 2 else { return .refused(.nothingToShare) }
        // Whatever the form showed: a share mirrored in from another device can
        // land while it is up.
        guard hike.communitySubmissionID == nil else { return .refused(.alreadyShared) }
        // The rules that need nothing but this hike, checked again because this
        // is the function that starts an upload. The retread rule needs a fetch
        // and is the form's.
        let eligibility = CommunityPublishingEligibility.of(
            importedFromListingID: hike.importedFromListingID,
            importedAuthorName: hike.importedAuthorName,
            distanceMeters: distanceMeters
        )
        if let reason = eligibility.reason { return .refused(.notEligible(reason)) }

        // Before any suspension (see the file's header).
        let details = SharedHikeDetails(
            hikeID: hike.id,
            title: hike.displayTitle,
            authorName: authorName,
            trackDescription: hike.trackDescription,
            hikeDate: hike.date,
            distanceMeters: distanceMeters,
            route: route,
            places: hike.places
        )
        // Still before the first suspension: it reads the hike's photos
        // synchronously and only then asks the disk.
        let photos = await sendablePhotos(of: hike, excluding: excluded, store: store)

        // One directory an attempt. The sweep is for an attempt that was
        // killed, where no `defer` runs.
        let workingDirectory = CommunityStaging.shareDirectory(of: details.hikeID)
        CommunityStaging.sweep()
        defer { CommunityStaging.discard(workingDirectory) }

        let staged = await prepare(
            details,
            photos: photos,
            in: workingDirectory,
            store: store
        )

        return await CommunityUploadQueueing.send(
            .route,
            photoIDs: staged.photoIDs,
            of: hike,
            save: save
        ) {
            try await transport.submit(staged.draft)
        }
    }

    /// Which of `hike`'s photographs a send from this device carries, in upload
    /// order. Photo rows mirror between a hiker's devices and their files do
    /// not, so it asks the disk.
    ///
    /// It reads the hike before it suspends.
    @MainActor
    static func sendablePhotos(
        of hike: Hike,
        excluding excluded: Set<UUID> = [],
        store: HikePhotoStore = .shared
    ) async -> [HikePhoto] {
        let offered = shareablePhotos(of: hike)
        let here = await photosOnThisDevice(among: offered, store: store)
        return selectedPhotos(from: offered, excluding: excluded, onThisDevice: here)
    }

    /// Which of `photos` this device has the files of, by id. `@concurrent`
    /// because it touches the file system once a photograph.
    @concurrent
    static func photosOnThisDevice(
        among photos: [HikePhoto],
        store: HikePhotoStore
    ) async -> Set<UUID> {
        Set(photos.lazy.filter { store.hasImage(for: $0) }.map(\.id))
    }

    /// Which of a hike's photographs go, and in what order. `offered` is
    /// ``shareablePhotos(of:)``, which has the order, and this only removes
    /// from it.
    ///
    /// The struck-off ones and the ones with no file here are dropped
    /// **before** the cap, so that the next picture takes the place of each.
    /// After it, they would only shorten the upload.
    static func selectedPhotos(
        from offered: [HikePhoto],
        excluding excluded: Set<UUID>,
        onThisDevice: Set<UUID>
    ) -> [HikePhoto] {
        Array(
            offered.lazy
                .filter { !excluded.contains($0.id) && onThisDevice.contains($0.id) }
                .prefix(maximumPhotos)
        )
    }

    /// The pictures a form must open with struck off: those with a copy up
    /// there already.
    @MainActor
    static func alreadySentPhotoIDs(of hike: Hike) -> Set<UUID> {
        // Over ``ownPhotos(of:)``, as the strip is, so that no tile is struck
        // off that is not drawn.
        Set(ownPhotos(of: hike).filter(\.hasBeenSentToCommunity).map(\.id))
    }

    /// Writes down that these pictures are now in the public database. It does
    /// not save: the caller does, in the same commit as the submission's name,
    /// so that neither is ever there without the other.
    ///
    /// A picture sent twice keeps its first stamp.
    @MainActor
    static func markSent(_ photoIDs: [UUID], on hike: Hike, at date: Date = .now) {
        guard !photoIDs.isEmpty else { return }
        let sent = Set(photoIDs)
        // Read out, stamped and written back once. Changed in place, every
        // stamp would copy and write the whole array again.
        var photos = hike.photos
        var stampedAny = false
        for index in photos.indices
        where sent.contains(photos[index].id) && !photos[index].hasBeenSentToCommunity {
            photos[index].sentToCommunityAt = date
            stampedAny = true
        }
        guard stampedAny else { return }
        hike.photos = photos
    }

    /// Every photograph the form offers, in the order the upload would take
    /// them, the ones struck off included. Those with a place on the route come
    /// first, then by time.
    ///
    /// The one place that order is written, and a statement of what may be
    /// published: it draws from ``ownPhotos(of:)`` and nothing wider.
    @MainActor
    static func shareablePhotos(of hike: Hike) -> [HikePhoto] {
        // Each half keeps the hike's order.
        let (unanchored, anchored) = ownPhotos(of: hike).partitioned(by: \.isAnchored)
        return anchored + unanchored
    }

    /// A hike's photographs minus the ones that came with somebody else's
    /// listing: the one gate both forms go through.
    ///
    /// A hike saved from the community carries its author's pictures and is the
    /// hike the contribution form offers to add photographs to. Without this
    /// they would be selected there, a tap from being sent back under another
    /// name.
    @MainActor
    static func ownPhotos(of hike: Hike) -> [HikePhoto] {
        // A row that records only a place, from a GPX waypoint, has no picture
        // behind it to send.
        hike.orderedPhotos.filter { $0.isOwn && !$0.recordsPlaceOnly }
    }

    /// Re-encodes the photographs and assembles the draft. `@concurrent`, or as
    /// many as ``maximumPhotos`` encodes run on the main actor.
    ///
    /// The ids come back beside the draft, because every field on a draft is
    /// published.
    @concurrent
    private static func prepare(
        _ details: SharedHikeDetails,
        photos: [HikePhoto],
        in directory: URL,
        store: HikePhotoStore
    ) async -> (draft: CommunitySubmissionDraft, photoIDs: [UUID]) {
        let places = TrailPlaceOrder.ordered(details.places, along: details.route).map { CommunityPlace($0.place) }
        // A photograph names its place only when that place is in this share.
        let staged = CommunityStaging.stagePhotos(
            photos,
            into: directory,
            store: store,
            places: Set(places.map(\.id))
        )
        let draft = CommunitySubmissionDraft(
            hikeID: details.hikeID,
            title: details.title,
            authorName: details.authorName,
            trackDescription: details.trackDescription,
            hikeDate: details.hikeDate,
            distanceMeters: details.distanceMeters,
            route: details.route,
            places: places,
            photoPins: staged.pins,
            photoFileURLs: staged.fileURLs,
            stagingDirectory: directory
        )
        return (draft, staged.photoIDs)
    }
}
