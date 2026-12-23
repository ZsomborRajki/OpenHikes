//
//  CommunityPhotoPublisher.swift
//  OpenHikes
//
//  Offers the photographs a hiker took on a trail that is already public, for a
//  reviewer to look at. It is ``CommunityPublisher`` without the route and the
//  words, and keeps the same rules: the staging directory is deleted on every
//  exit, the `@Model` is read before any suspension, and the re-encode, the cap
//  and the order are that type's.
//
//  **A contribution with no photographs is refused.** That is an ordinary case
//  here: a hiker who saved a trail and has not photographed it yet reaches the
//  same button. The disk is asked and not the rows, because rows mirror between
//  devices and files do not.
//

import Foundation
import OpenHikesData
import SwiftData

/// Everything read off the `@Model` before any suspension, in one value that
/// can cross to the encoding executor.
nonisolated struct ContributedPhotoDetails: Sendable {
    var hikeID: UUID
    var target: CommunityPhotoTarget
    var authorName: String
    var takenOn: Date
}

nonisolated enum CommunityPhotoPublisher {
    /// Offers `hike`'s photographs to the hike `target` names, and records what
    /// came of it (``CommunityUploadQueueing``).
    ///
    /// - Parameter target: Where they go, from
    ///   ``CommunityPublishingEligibility/photographsOnly(_:because:)`` or from
    ///   the hike's own listing
    ///   (``CommunityPhotoTarget/published(listingID:title:)``).
    /// - Parameter excludingPhotos: The pictures struck off on the form, by id,
    ///   applied before the cap
    ///   (``CommunityPublisher/selectedPhotos(from:excluding:onThisDevice:)``).
    @MainActor
    static func contribute(
        _ hike: Hike,
        to target: CommunityPhotoTarget,
        authorName: String,
        transport: any CommunityTransporting,
        excludingPhotos excluded: Set<UUID> = [],
        store: HikePhotoStore = .shared,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> CommunitySendOutcome {
        let details = ContributedPhotoDetails(
            hikeID: hike.id,
            target: target,
            authorName: authorName,
            takenOn: hike.date
        )
        let photos = await CommunityPublisher.sendablePhotos(
            of: hike,
            excluding: excluded,
            store: store
        )
        // Before the directory is made. Checked again below, for a file that is
        // here and will not read.
        guard !photos.isEmpty else { return .refused(.noPhotosToShare) }

        let workingDirectory = CommunityStaging.contributionDirectory(of: details.hikeID)
        CommunityStaging.sweep()
        defer { CommunityStaging.discard(workingDirectory) }

        let staged = await prepare(details, photos: photos, in: workingDirectory, store: store)
        // An upload of nothing would still be a public record and a row in a
        // reviewer's queue.
        guard !staged.draft.photoFileURLs.isEmpty else { return .refused(.noPhotosToShare) }

        return await CommunityUploadQueueing.send(
            .photos,
            photoIDs: staged.photoIDs,
            of: hike,
            save: save
        ) {
            try await transport.submitPhotos(staged.draft)
        }
    }

    /// Re-encodes the photographs and assembles the draft.
    ///
    /// `@concurrent`, because the caller is the main actor and this is up to
    /// ``CommunityPublisher/maximumPhotos`` JPEG encodes.
    @concurrent
    private static func prepare(
        _ details: ContributedPhotoDetails,
        photos: [HikePhoto],
        in directory: URL,
        store: HikePhotoStore
    ) async -> (draft: CommunityPhotoDraft, photoIDs: [UUID]) {
        let staged = CommunityStaging.stagePhotos(photos, into: directory, store: store)
        let draft = CommunityPhotoDraft(
            target: details.target,
            hikeID: details.hikeID,
            authorName: details.authorName,
            takenOn: details.takenOn,
            photoPins: staged.pins,
            photoFileURLs: staged.fileURLs,
            stagingDirectory: directory
        )
        return (draft, staged.photoIDs)
    }
}
