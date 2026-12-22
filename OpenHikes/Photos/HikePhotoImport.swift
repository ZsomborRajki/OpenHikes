//
//  HikePhotoImport.swift
//  OpenHikes
//
//  Adding a photo to a hike, and taking one away again.
//
//  The order matters and is the same on every path: the app's own copy is
//  written first, and only then is anything else attempted. A photo library
//  save that is refused, a hike whose route turns out to have no coordinate to
//  pin to — neither is allowed to be the difference between having the picture
//  and not having it.
//
//  Adding is a file and a row, and the row is what makes the file a photo. So
//  the attach is *saved* before the add reports success, and a save the store
//  refuses takes the whole attempt back — the row out of the hike, the bytes
//  off disk — rather than leaving a picture that the gallery shows now and
//  will have forgotten by the next launch. The optional photo-library mirror
//  waits for that commit too: the copy in the user's library is the one thing
//  here nothing can take back, and it must never be all that survives an
//  import OpenHikes itself failed to keep. Once that copy exists, its
//  identifier is recorded on the photo, so the next read of the library knows
//  it for the photograph the hike already holds rather than offering it back.
//
//  Deleting is the mirror image: the metadata goes on the main actor, where
//  the `@Model` lives, and the files go afterwards on the concurrent executor.
//  A file left behind by a failed delete is wasted space; a `Hike` still
//  claiming a file that is gone is a broken gallery tile.
//
//  Which is why the detach is *saved* before the files go, rather than left to
//  the next autosave. The two halves cannot be made simultaneous, so the only
//  choice is which way an interruption between them falls: a row that is gone
//  from disk leaves an unclaimed file, which
//  ``OpenHikesModel/reclaimOrphanedPhotos(in:store:)`` sweeps at the next
//  launch, while erasing first would leave the row back in the hike after a
//  kill — pointing at pixels that no sweep can bring back.
//

import CoreLocation
import Foundation
import OpenHikesData
import os
import SwiftData

nonisolated enum HikePhotoImport {
    /// Stores image bytes and attaches them to `hike`.
    ///
    /// - Parameter savesToPhotoLibrary: The user's opt-in — see
    ///   ``SettingsSwitch/savePhotosToLibrary``. Off by default, and the reason
    ///   the library permission prompt appears here rather than at launch.
    /// - Parameter assetLocalIdentifier: The library asset these bytes were
    ///   copied out of, for a photo that came out of the user's photo library
    ///   — found by ``LibraryPhotoMatcher``, or handed over by the picker.
    ///   Recorded so the same picture cannot be attached to one walk twice,
    ///   and checked here before anything is written.
    /// - Parameter matchEvidence: How the coordinate above was arrived at, for
    ///   the same case. `nil` for every photo the app itself placed.
    /// - Parameter license: The open licence a Wikimedia Commons photograph was
    ///   copied under — see ``HikePhotoLicense``. `nil` for everything else.
    /// - Parameter pinStillHolds: Asked last, once the bytes are on disk and
    ///   before anything is attached, whether `coordinate` still describes the
    ///   hike. A pin worked out from the hike's line rests on the line as it
    ///   was read, and every wait since, this write included, is one an edit
    ///   can land in (#1280). `false` takes the attempt back, file and all, as
    ///   a hike that went during the write does. A pin that was not worked out
    ///   from the line holds whatever happens to it.
    /// - Parameter libraryWriter: The seam the mirrored copy goes through, so
    ///   a test can watch what it was handed without a photo library to write
    ///   into.
    /// - Parameter save: The seam the commit goes through, the same one
    ///   ``remove(_:from:store:save:)`` takes, so a test can watch what is on
    ///   disk at the moment the attach lands, or refuse it.
    /// - Returns: The stored photo, or `nil` when the bytes were not an image,
    ///   could not be written, the hike went away while they were being
    ///   written, `pinStillHolds` said no, or the attach could not be
    ///   committed. A photo this hike already holds for `assetLocalIdentifier`
    ///   comes back as-is: the asset is in the walk, which is what the caller
    ///   asked for, so this is a success and not a failure to report — unless
    ///   it was to be filed under `placeID` and that move could not be
    ///   committed, which is `nil` like any other attach the store refused.
    ///
    /// A returned photo is on disk in both halves — file and row — rather than
    /// merely started. See this file's header for why the commit is here and
    /// not left to the next autosave.
    @MainActor
    @discardableResult static func add(
        _ data: Data,
        to hike: Hike,
        coordinate: CLLocationCoordinate2D?,
        savesToPhotoLibrary: Bool,
        capturedAt: Date = .now,
        assetLocalIdentifier: String? = nil,
        matchEvidence: PhotoMatchEvidence? = nil,
        importedFromListingID: String? = nil,
        importedAuthorName: String? = nil,
        license: HikePhotoLicense? = nil,
        placeID: UUID? = nil,
        pinStillHolds: @MainActor () async -> Bool = { true },
        store: HikePhotoStore = .shared,
        libraryWriter: any PhotoLibraryWriting = PhotoLibraryWriter(),
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> HikePhoto? {
        // Asked before the bytes are written rather than after, so a repeat
        // costs no file and no decode. The scan filters its own offers by the
        // same identifiers, but the picker cannot: it hands over whatever the
        // user tapped, and a selection that overlaps an earlier one is an
        // ordinary thing to do — the picker shows no sign of what this app
        // already has.
        if let assetLocalIdentifier,
           let existing = hike.importedPhoto(forAsset: assetLocalIdentifier) {
            return refiled(existing, under: placeID, in: hike, save)
        }
        guard var photo = await stored(
            data,
            capturedAt: capturedAt,
            coordinate: coordinate,
            origin: HikePhoto.Origin(
                assetLocalIdentifier: assetLocalIdentifier,
                matchEvidence: matchEvidence,
                importedFromListingID: importedFromListingID,
                importedAuthorName: importedAuthorName,
                license: license
            ),
            in: store
        ) else { return nil }
        // Asked with the bytes on disk, so the write is one more wait behind
        // the answer rather than one after it, and only this actor's own work
        // below stands between the answer and the attach.
        guard await pinStillHolds() else {
            discardFiles([photo], from: store)
            return nil
        }
        // The write and the look above are each an `await`, and an import can
        // spend seconds in them — long enough for the user to pop back to the
        // list and swipe the hike away. Writing to a hike that is no longer in
        // the store succeeds and persists nothing, so the file just written
        // would have nothing left to claim it; it goes with the attempt.
        guard hike.isAttached else {
            discardFiles([photo], from: store)
            return nil
        }
        // And long enough for the other library surface to have attached this
        // very asset in the meantime — the scan and the picker are two ways to
        // reach the same photograph, and only a check on this side of the
        // suspension can see the one that got there first.
        if let assetLocalIdentifier,
           let existing = hike.importedPhoto(forAsset: assetLocalIdentifier) {
            discardFiles([photo], from: store)
            return refiled(existing, under: placeID, in: hike, save)
        }
        // Filed under its place only if the place is still there: it can be
        // removed while the bytes are being written, and a link to a place
        // that has gone would file the photograph nowhere anybody can see.
        photo.placeID = placeID.flatMap { id in hike.trailPoints?.contains { $0.id == id } == true ? id : nil }
        hike.addPhoto(photo)
        // The attach is committed here rather than left to the next autosave,
        // and everything after this line depends on it having landed. A save
        // the store refuses would otherwise leave the picture on screen until
        // the app is next launched, with its file swept as an orphan in the
        // meantime — a photo the user was told they had, taken back without a
        // word. Both halves go instead, and the caller is told at once.
        guard persisted(
            hike,
            save,
            refusal: "Dropped a photo whose attach could not be saved"
        ) else {
            hike.removePhoto(id: photo.id)
            discardFiles([photo], from: store)
            return nil
        }
        if savesToPhotoLibrary {
            // Read back off the stored photo rather than from the arguments,
            // so the copy in the user's library and the copy in the app carry
            // the same claims about when and where it was taken. `coordinate`
            // is genuinely absent for a photo the app could not place, and an
            // absent location is written as an absent one.
            let asset = await libraryWriter.save(
                data,
                fileExtension: photo.pathExtension,
                capturedAt: photo.capturedAt,
                coordinate: photo.coordinate
            )
            if let asset, let linked = linked(photo, toAsset: asset, in: hike, store: store, save) {
                photo = linked
            }
        }
        return photo
    }

    /// Ties a mirrored photo to the copy the mirror made, so that copy is
    /// recognised as this photograph when the library is next read rather
    /// than offered back to the hike as a new one.
    ///
    /// Committed like the attach, but a store that refuses it takes nothing
    /// back: the photograph is kept either way, the link is still true in
    /// memory for the next autosave to carry, and the worst a lost link costs
    /// is the copy being offered once more. `nil` when the hike or the photo
    /// went away during the mirror's `await`.
    ///
    /// The library can expose its copy before the mirror returns. If a picker
    /// or discovery import already attached it, keep the capture and its
    /// metadata, carrying over any place filing and publication stamp from the
    /// import. Its duplicate files go only after their rows' removal commits.
    @MainActor
    private static func linked(
        _ photo: HikePhoto,
        toAsset asset: String,
        in hike: Hike,
        store: HikePhotoStore,
        _ save: (ModelContext) throws -> Void
    ) -> HikePhoto? {
        guard hike.isAttached,
              var linked = hike.linkPhoto(id: photo.id, toAsset: asset),
              linked.assetLocalIdentifier == asset
        else { return nil }
        let photos = hike.photos
        let duplicates = photos.filter { $0.id != linked.id && $0.assetLocalIdentifier == asset }
        if !duplicates.isEmpty {
            if let placeID = duplicates.last(where: { $0.placeID != nil })?.placeID,
               hike.trailPoints?.contains(where: { $0.id == placeID }) == true {
                linked.placeID = placeID
            }
            if linked.sentToCommunityAt == nil {
                linked.sentToCommunityAt = duplicates.compactMap(\.sentToCommunityAt).min()
            }
            hike.photos = photos.compactMap { current in
                if current.id == linked.id { return linked }
                return current.assetLocalIdentifier == asset ? nil : current
            }
        }
        let committed = persisted(
            hike,
            save,
            refusal: "Kept a mirrored photo's link to its library copy unsaved"
        )
        if committed {
            discardFiles(duplicates, from: store)
        } else if !duplicates.isEmpty {
            // The old rows still claim these files on disk. Keep them claimed
            // in memory too, so neither a cleanup nor the next autosave loses
            // a photograph after the store refused its removal.
            hike.photos = photos
            return photos.first { $0.id == linked.id }
        }
        return linked
    }

    /// A photograph the hike already holds, picked again from a place's
    /// screen: the asset is in the walk, so what the hiker is asking for is
    /// that it be filed under the place. Picked again from anywhere else, it
    /// is left where it is.
    ///
    /// The move is committed like any attach, and a save the store refuses
    /// puts the photograph back where it was filed and comes back `nil`.
    /// Reported as a success, it would sit under the place until the next
    /// launch and then be back where it started, with nobody told.
    @MainActor
    private static func refiled(
        _ existing: HikePhoto,
        under placeID: UUID?,
        in hike: Hike,
        _ save: (ModelContext) throws -> Void
    ) -> HikePhoto? {
        guard let placeID, existing.placeID != placeID,
              hike.trailPoints?.contains(where: { $0.id == placeID }) == true,
              let refiled = hike.filePhoto(id: existing.id, underPlace: placeID)
        else { return existing }
        guard persisted(
            hike,
            save,
            refusal: "Kept a photo where it was filed when its move to a place could not be saved"
        ) else {
            hike.filePhoto(id: existing.id, underPlace: existing.placeID)
            return nil
        }
        return refiled
    }

    /// Encodes a frame straight off the camera, then stores it as above.
    ///
    /// - Parameter capturedAt: Only the fallback. The frame's own shutter time
    ///   wins whenever the camera reported one, because it is the truthful
    ///   answer and this is not: a capture reaches here when the user accepts
    ///   the shot, which is after an unbounded look at it in the review
    ///   screen, and ``HikePhoto/capturedAt`` is what places the picture on
    ///   the elevation profile and orders the gallery. See
    ///   ``CameraCaptureMetadata``.
    @MainActor
    @discardableResult static func add(
        captured frame: CapturedFrame,
        to hike: Hike,
        coordinate: CLLocationCoordinate2D?,
        savesToPhotoLibrary: Bool,
        capturedAt: Date = .now,
        placeID: UUID? = nil,
        store: HikePhotoStore = .shared,
        libraryWriter: any PhotoLibraryWriting = PhotoLibraryWriter(),
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> HikePhoto? {
        guard let data = await encoded(frame, in: store) else { return nil }
        return await add(
            data,
            to: hike,
            coordinate: coordinate,
            savesToPhotoLibrary: savesToPhotoLibrary,
            capturedAt: frame.capturedAt ?? capturedAt,
            placeID: placeID,
            store: store,
            libraryWriter: libraryWriter,
            save: save
        )
    }

    /// Detaches one photo, persists the detach, and only then deletes its
    /// files.
    ///
    /// The save is what makes this durable rather than merely started — see
    /// this file's header for why the order is this way round and not the
    /// other.
    ///
    /// A save that fails puts the photo back. The row and the file are the two
    /// halves of one picture, and a gallery that has forgotten a photo whose
    /// file is still on disk is a photo that returns at the next launch: the
    /// removal the user asked for would have undone itself, quietly, later.
    /// Leaving it in place is the same answer given at once, and the caller is
    /// told, because a gallery that moved off the photograph to delete it has
    /// to come back to it — see ``PhotoViewerDeletion``.
    ///
    /// - Parameter save: The seam the commit goes through, so a test can watch
    ///   what is on disk at the moment the detach lands, or refuse it.
    /// - Returns: `false` when the store refused the detach and the photo is
    ///   back in the hike. `true` once the detach is on disk, and for a photo
    ///   the hike did not hold, which leaves nothing to take out.
    @MainActor
    @discardableResult static func remove(
        _ photo: HikePhoto,
        from hike: Hike,
        store: HikePhotoStore = .shared,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Bool {
        guard let removed = hike.removePhoto(id: photo.id) else { return true }
        guard persisted(
            hike,
            save,
            refusal: "Kept a photo whose removal could not be saved"
        ) else {
            hike.addPhoto(removed)
            return false
        }
        discardFiles([removed], from: store)
        return true
    }

    /// Commits the store `hike` lives in, and reports whether the change is on
    /// disk.
    ///
    /// `true` for a hike with no context at all: nothing persisted the row in
    /// the first place, so nothing can bring it back and the files are free to
    /// go. A hike being added to has already been checked for attachment, so
    /// this case is the removal path's alone.
    ///
    /// - Parameter refusal: What was done about a save that failed, for the
    ///   log — each caller undoes something different.
    @MainActor
    private static func persisted(
        _ hike: Hike,
        _ save: (ModelContext) throws -> Void,
        refusal: String
    ) -> Bool {
        guard let context = hike.modelContext else { return true }
        do {
            try save(context)
            return true
        } catch {
            HikePhotoStore.logger.error(
                """
                \(refusal, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return false
        }
    }

    /// Fire-and-forget: by the time this is reached the metadata half is
    /// already settled, so a delete that fails costs disk space until the next
    /// launch sweep and nothing else — and there is no screen where waiting
    /// for it would tell the user anything.
    ///
    /// "Already settled" is a precondition, not an observation. Every caller
    /// has to have committed the metadata half first — see
    /// ``remove(_:from:store:save:)`` for one photo and
    /// ``HikeDeletion/delete(_:store:save:)`` for a whole hike.
    @MainActor
    static func discardFiles(
        _ photos: [HikePhoto],
        from store: HikePhotoStore = .shared
    ) {
        discardFiles(photos.map(HikePhotoStore.PhotoFiles.init), from: store)
    }

    /// The same, from names snapshotted while the photos were still attached.
    ///
    /// What a whole-hike deletion holds: its photos go out of the store with
    /// the hike, so the only thing left to erase them by is what was read
    /// before they went.
    @MainActor
    static func discardFiles(
        _ files: [HikePhotoStore.PhotoFiles],
        from store: HikePhotoStore = .shared
    ) {
        guard !files.isEmpty else { return }
        Task(priority: .utility) { await erase(files, in: store) }
    }

    // MARK: - Off the main thread

    @concurrent
    private static func stored(
        _ data: Data,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?,
        origin: HikePhoto.Origin,
        in store: HikePhotoStore
    ) async -> HikePhoto? {
        store.store(data, capturedAt: capturedAt, coordinate: coordinate, origin: origin)
    }

    @concurrent
    private static func encoded(
        _ frame: CapturedFrame,
        in store: HikePhotoStore
    ) async -> Data? {
        store.encode(frame.image)
    }

    @concurrent
    private static func erase(
        _ files: [HikePhotoStore.PhotoFiles],
        in store: HikePhotoStore
    ) async {
        store.remove(files)
    }
}
