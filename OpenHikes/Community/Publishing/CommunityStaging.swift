//
//  CommunityStaging.swift
//  OpenHikes
//
//  Where Community puts the files it is still working on, and what removes the
//  ones nobody came back for.
//
//  A preview and a share each delete their own directory on the way out. An app
//  killed in the background, the ordinary end of a long share, does not get to,
//  and every name is unique, so nothing would reuse the path either. So all of
//  them are in one parent, and the next piece of work sweeps it.
//

import Foundation
import OpenHikesData

/// The temporary directories Community writes into, and their sweep.
nonisolated enum CommunityStaging {
    /// The one parent everything is staged under, so that the sweep never has
    /// to pick its entries out of `tmp` by name.
    static var directory: URL {
        FileManager.default.temporaryDirectory
            .appending(path: "Community", directoryHint: .isDirectory)
    }

    /// The directory one visit to one listing downloads into.
    ///
    /// The session makes it unique, because
    /// ``CommunityHikeView/discardDownloads(at:after:)`` removes whatever is at
    /// this path: with one name for two visits, the first one's discard would
    /// take the second one's photographs.
    static func previewDirectory(of listing: CommunityListing, in session: UUID) -> URL {
        directory.appending(
            path: "CommunityHike-\(listing.id)-\(session.uuidString)",
            directoryHint: .isDirectory
        )
    }

    /// The directory one attempt to share one hike stages into. One per
    /// *attempt*, because a share killed in mid-upload leaves its directory
    /// behind, and the next one must not stage among its files.
    ///
    /// - Parameter attempt: Unique to this share. A suite passes its own.
    static func shareDirectory(of hikeID: UUID, attempt: UUID = UUID()) -> URL {
        directory.appending(
            path: "CommunityShare-\(hikeID.uuidString)-\(attempt.uuidString)",
            directoryHint: .isDirectory
        )
    }

    /// The directory one attempt to contribute one hike's photographs stages
    /// into, unique for a share's reason. Its own name, for whoever looks at
    /// `tmp` and asks what left it behind.
    static func contributionDirectory(of hikeID: UUID, attempt: UUID = UUID()) -> URL {
        directory.appending(
            path: "CommunityPhotos-\(hikeID.uuidString)-\(attempt.uuidString)",
            directoryHint: .isDirectory
        )
    }

    /// How long an entry is left alone before a later preview or share removes
    /// it.
    ///
    /// An entry is judged by when it was last written and not by whether
    /// anything holds it, and a sweep runs while an earlier preview may still
    /// be downloading. So this has to outlast a download over the worst
    /// connection a hiker will wait through. Too long costs only space.
    private static let lifetime: TimeInterval = 6 * 3600

    /// Removes everything staged before `cutoff`
    /// (``StagedFiles/purge(in:before:)``).
    static func purgeAbandoned(in parent: URL, before cutoff: Date) {
        StagedFiles.purge(in: parent, before: cutoff)
    }

    /// The photographs one upload carries, re-encoded into `directory`.
    ///
    /// **The three arrays describe each other, index for index.** A photograph
    /// that will not encode, or whose file is on another device, is *dropped*
    /// and does not fail the upload. So its pin and its id are appended only
    /// beside a file that exists: a picture that did not go must not be stamped
    /// as sent (``HikePhoto/sentToCommunityAt``).
    ///
    /// The file names are positional, so a caller must not reorder afterwards.
    ///
    /// - Parameter places: The ids of the places going with this upload. A
    ///   photograph filed under one of them says so in its pin, and any other
    ///   ``HikePhoto/placeID`` is left behind. Empty for a contribution, whose
    ///   trail has places of its own.
    /// - Returns: The pins, the files and the ids, in upload order.
    static func stagePhotos(
        _ photos: [HikePhoto],
        into directory: URL,
        store: HikePhotoStore,
        places: Set<UUID> = []
    ) -> StagedPhotos {
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        var staged = StagedPhotos()
        for (index, photo) in photos.enumerated() {
            guard let url = store.exportCopy(
                of: photo,
                maxPixelSize: CommunityPublisher.photoMaxPixelSize,
                quality: CommunityPublisher.photoQuality,
                named: "photo-\(index).jpeg",
                into: directory
            ) else { continue }
            staged.fileURLs.append(url)
            staged.pins.append(
                CommunityPhotoPin(
                    capturedAt: photo.capturedAt,
                    coordinate: photo.coordinate,
                    placeID: photo.placeID.flatMap { places.contains($0) ? $0 : nil }
                )
            )
            staged.photoIDs.append(photo.id)
        }
        return staged
    }

    /// Removes everything an attempt staged, whatever happened. Off the main
    /// actor and not waited for; what a kill leaves is ``sweep()``'s.
    static func discard(_ directory: URL) {
        StagedFiles.remove(directory)
    }

    /// Sweeps the staging parent on the way into work that is about to stage
    /// something. Detached, because it must not hold up the fetch a hiker is
    /// waiting for.
    static func sweep() {
        Task.detached(priority: .utility) {
            purgeAbandoned(in: directory, before: .now - lifetime)
        }
    }
}

/// What one pass of ``CommunityStaging/stagePhotos(_:into:store:places:)``
/// wrote: a pin, a file and the row it came from, index for index.
nonisolated struct StagedPhotos: Sendable {
    var pins: [CommunityPhotoPin] = []
    var fileURLs: [URL] = []
    var photoIDs: [UUID] = []
}
