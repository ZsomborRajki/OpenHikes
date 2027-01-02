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
//  - **What is written about the upload, and when**, is
//    ``CommunityUploadQueueing``'s.
//  - **The photographs are re-encoded**, which strips the camera's data and the
//    original location.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import SwiftData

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
    /// A refusal leaves nothing of this attempt in the public database, so
    /// trying again is safe. An upload that was not queued, or whose answer was
    /// lost, is ``CommunitySendOutcome/unfinished(_:)``, and
    /// ``CommunityUploadQueueing/finish(_:hike:transport:now:save:)`` repairs
    /// it.
    ///
    /// - Parameter authorName: What to publish it under, in the hiker's own
    ///   words.
    /// - Parameter excludingPhotos: The photographs the hiker struck off, by
    ///   id.
    /// - Parameter line: `hike`'s line, as the form read it. `nil` decodes the
    ///   hike's own on the main actor.
    @MainActor
    static func share(
        _ hike: Hike,
        authorName: String,
        transport: any CommunityPublishing,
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

        let workingDirectory = CommunityStaging.shareDirectory(of: hike.id)
        // Before any suspension (see the file's header). The places and the
        // photographs are ``prepare(_:places:photos:store:)``'s.
        let details = CommunitySubmissionDraft(
            hikeID: hike.id,
            title: hike.displayTitle,
            authorName: authorName,
            trackDescription: hike.trackDescription,
            hikeDate: hike.date,
            distanceMeters: distanceMeters,
            route: withoutMotion(route),
            photoPins: [],
            photoFileURLs: [],
            stagingDirectory: workingDirectory
        )
        let places = hike.places
        // Still before the first suspension: it reads the hike's photos
        // synchronously and only then asks the disk.
        let photos = await sendablePhotos(of: hike, excluding: excluded, store: store)

        // The sweep is for an attempt that was killed, where no `defer` runs.
        CommunityStaging.sweep()
        defer { StagedFiles.remove(workingDirectory) }

        let staged = await prepare(details, places: places, photos: photos, store: store)

        return await CommunityUploadQueueing.send(
            .route,
            submissionID: staged.draft.submissionID,
            photoIDs: staged.photoIDs,
            of: hike,
            save: save
        ) {
            try await transport.submit(staged.draft)
        }
    }

    /// `route` without Core Motion's judgement of each point, which the form does
    /// not say is sent.
    static func withoutMotion(_ route: [RouteCoordinate]) -> [RouteCoordinate] {
        route.map { point in
            var point = point
            point.motion = nil
            return point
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

    /// Which of `photos` this device has the files of, by id.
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

    /// Writes down that these pictures are now in the public database, in the
    /// upload `submissionID` names. It does not save: the caller does, in the
    /// same commit as the submission's name, so that neither is ever there
    /// without the other.
    ///
    /// An upload without pictures is listed too: once another device's has the
    /// hike's column, the list is all that names it.
    ///
    /// A picture sent twice keeps its first stamp, and gets the name of every
    /// contributed set it went with.
    ///
    /// - Parameter date: The same one each time this upload is written down, and
    ///   no other upload's: ``unmarkSent(by:on:)`` finds its pictures by it.
    @MainActor
    static func markSent(
        _ photoIDs: [UUID],
        by submissionID: String,
        as kind: CommunityUploadKind,
        on hike: Hike,
        at date: Date
    ) {
        let isContribution = kind == .photos
        if !hike.sentCommunityPhotos.contains(where: { $0.submissionID == submissionID }) {
            hike.sentCommunityPhotos.append(SentCommunityPhotos(
                submissionID: submissionID,
                photoIDs: photoIDs,
                sentAt: date,
                isContribution: isContribution
            ))
        }
        let sent = Set(photoIDs)
        let before = hike.photos
        let photos = before.map { photo in
            guard sent.contains(photo.id) else { return photo }
            var photo = photo
            photo.sentToCommunityAt = photo.sentToCommunityAt ?? date
            let names = photo.contributedInSubmissions ?? []
            if isContribution, !names.contains(submissionID) {
                photo.contributedInSubmissions = names + [submissionID]
            }
            return photo
        }
        // Once, and only for a change: the write is a sync.
        if photos != before { hike.photos = photos }
    }

    /// Writes down a set that `hike`'s column alone names, before another set's
    /// name takes its place. Releases up to 1.8.1 kept it nowhere else.
    ///
    /// Nothing says which photographs went with it, so every one that was sent
    /// and names no set gets the name: it has to outlive any of them.
    @MainActor
    static func keepContribution(_ submissionID: String, of hike: Hike) {
        guard !hike.contributedPhotoSubmissions.contains(submissionID) else { return }
        let sent = hike.photos.filter { $0.hasBeenSentToCommunity && $0.contributedInSubmissions == nil }
        let last = sent.compactMap(\.sentToCommunityAt).max() ?? .now
        markSent(sent.map(\.id), by: submissionID, as: .photos, on: hike, at: last)
    }

    /// Takes back what ``markSent(_:by:as:on:at:)`` wrote about an upload that
    /// is gone, so that its pictures are offered again. It does not save either.
    ///
    /// Its name goes from every picture, on any device. The marks go by this
    /// device's list: a picture that another upload from this device holds too
    /// stays marked, by that one. So does one with another date: an upload that
    /// this device may know nothing of had it before. An upload sent from
    /// another device, or by a build that kept no list, takes no mark back.
    @MainActor
    static func unmarkSent(by submissionID: String, on hike: Hike) {
        // The marks can be on disk without the list, which is in the other
        // store. The upload is still unanswered then, and has their date.
        let unanswered = [hike.unansweredUpload, hike.unansweredPhotoUpload].compactMap(\.self)
        let listed = hike.sentCommunityPhotos.first { $0.submissionID == submissionID }?.sentAt
        let sentAt = listed ?? unanswered.first { $0.submissionID == submissionID }?.lastSentAt
        let others = hike.sentCommunityPhotos.filter { $0.submissionID != submissionID }
        if listed != nil { hike.sentCommunityPhotos = others }
        let photos = hike.photos.map { photo in
            var photo = photo
            photo.contributedInSubmissions?.removeAll { $0 == submissionID }
            if photo.contributedInSubmissions?.isEmpty == true { photo.contributedInSubmissions = nil }
            if let sentAt, photo.sentToCommunityAt == sentAt {
                photo.sentToCommunityAt = others.first { $0.photoIDs.contains(photo.id) }?.sentAt
            }
            return photo
        }
        // An upload that never arrived marked none, and the write is a sync.
        if photos != hike.photos { hike.photos = photos }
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

    /// Puts the hike's places, in walking order, and its re-encoded photographs
    /// into `draft`.
    ///
    /// The order is worked out here and not where the hike is read, because it
    /// projects every place onto every segment.
    ///
    /// The ids come back beside the draft, because every field on a draft is
    /// published.
    @concurrent
    private static func prepare(
        _ draft: CommunitySubmissionDraft,
        places: [TrailPlace],
        photos: [HikePhoto],
        store: HikePhotoStore
    ) async -> (draft: CommunitySubmissionDraft, photoIDs: [UUID]) {
        var draft = draft
        draft.places = TrailPlaceOrder.ordered(places, along: draft.route).map { CommunityPlace($0.place) }
        // A photograph names its place only when that place is in this share.
        let staged = CommunityStaging.stagePhotos(
            photos,
            into: draft.stagingDirectory,
            store: store,
            places: Set(draft.places.map(\.id))
        )
        draft.photoPins = staged.pins
        draft.photoFileURLs = staged.fileURLs
        return (draft, staged.photoIDs)
    }
}
