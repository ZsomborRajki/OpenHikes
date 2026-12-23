//
//  CommunityPhotoPublisher.swift
//  OpenHikes
//
//  Turning the photographs a hiker took on a trail that is already public into
//  a submission somebody may one day review.
//
//  ``CommunityPublisher`` with the route, the title and the prose taken out —
//  and that subtraction is the entire feature. What a hiker brings back from a
//  trail somebody else published is not a route that list needs a second copy
//  of; it is the pictures, which a curated OpenStreetMap route has *none* of
//  and a published hike has only its author's.
//
//  Everything that made the hike publisher careful applies here unchanged, so
//  it is worth saying which things rather than restating why:
//
//  - the staging directory is created here, owned here, and deleted here on
//    every exit, so a failed upload leaves nothing on disk;
//  - the `@Model` is read once, on the main actor, before any suspension;
//  - ``Hike/communityPhotoSubmissionID`` is written **after** CloudKit has
//    accepted, because writing it first would make a failed send look like a
//    successful one for good — and written even when only the review notice
//    failed, because the pictures are up there either way and forgetting them
//    would send them again; see ``CommunityUploadQueueing``;
//  - the re-encode, the cap and the ordering are ``CommunityPublisher``'s own
//    constants rather than a second opinion about them.
//
//  ## The one rule that is new
//
//  **A contribution with no photographs is not a contribution.** A hike share
//  refuses a hike with no route; this refuses a set with no pictures, and it
//  is the same kind of floor. It matters more here because the empty case is
//  *ordinary*: a hiker who saved a trail and has not photographed it yet
//  reaches the same button, and the honest answer is that there is nothing to
//  send rather than an upload carrying a credit and two empty fields.
//
//  Photo *rows* mirror between a hiker's devices and photo *files* do not —
//  see *Photo pixels stay on the device the photo was added on* in the
//  repository instructions — so "no photographs" here means none this device
//  can actually send, which is asked of the disk and not of the rows.
//

import Foundation
import OpenHikesData
import SwiftData

/// Everything read off the `@Model` before any suspension, in one value that
/// can cross to the encoding executor.
///
/// ``SharedHikeDetails``'s opposite number, and deliberately a different type
/// for the reason that one is deliberately not ``GPXExport/Track``: these are
/// two different subsets of a hike that would drift the moment either grew a
/// field.
nonisolated struct ContributedPhotoDetails: Sendable {
    var hikeID: UUID
    var target: CommunityPhotoTarget
    var authorName: String
    var takenOn: Date
}

nonisolated enum CommunityPhotoPublisher {
    /// Offers `hike`'s photographs to the hike `target` names, waiting for
    /// CloudKit to accept them.
    ///
    /// Two saves, as ``CommunityPublisher/share(_:authorName:transport:excludingPhotos:store:line:save:)``
    /// is: when only the one that queues the set for review fails, the answer
    /// is ``CommunitySendOutcome/uploadedNotQueued(_:)``, the set's name is
    /// kept, and ``CommunityUploadQueueing/finish(_:hike:transport:save:)``
    /// sends the missing entry. A retry that uploaded again would leave a
    /// second copy of every photograph and the first outside the queue.
    ///
    /// - Parameter target: Where they go. Comes from
    ///   ``CommunityPublishingEligibility/photographsOnly(_:because:)``, which
    ///   is the only thing that produces one — so a contribution can never be
    ///   aimed anywhere except at a trail the app has established is already
    ///   in the list.
    /// - Parameter authorName: What to credit them to. The hiker's own words,
    ///   the same ``SettingsKey/communityAuthorName`` a shared hike uses.
    /// - Parameter excludingPhotos: The pictures struck off on the form, by
    ///   id. Applied *before* the cap, for the reason
    ///   ``CommunityPublisher/selectedPhotos(from:excluding:onThisDevice:)`` applies it
    ///   before the cap: taking one out should let the next one in.
    /// - Parameter save: The commit seam, the same shape every other write in
    ///   this feature takes one in.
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
        // Checked before the directory is made, because the common way to get
        // here with nothing to send is a hike nobody has photographed — or one
        // photographed on another device, whose rows have no file here. The
        // re-encode is checked below too, for a file that is here and will
        // not read.
        guard !photos.isEmpty else { return .refused(.noPhotosToShare) }

        let workingDirectory = CommunityStaging.contributionDirectory(of: details.hikeID)
        CommunityStaging.sweep()
        defer { CommunityStaging.discard(workingDirectory) }

        let staged = await prepare(details, photos: photos, in: workingDirectory, store: store)
        // Every row this device holds a file for failed to encode, or held no
        // file at all. Refused rather than sent: an upload of nothing is a
        // record in a public database, a row in a reviewer's queue, and a
        // hiker told their pictures are waiting when none of them left.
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

    /// Re-encodes the photographs and assembles the draft, entirely off the
    /// main actor.
    ///
    /// `@concurrent` rather than a bare `nonisolated async` for the reason
    /// ``CommunityPublisher/prepare(_:photos:in:store:)`` is: the caller is
    /// the main actor, and up to ``CommunityPublisher/maximumPhotos`` JPEG
    /// encodes belong anywhere else.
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
