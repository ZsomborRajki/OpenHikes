//
//  HikePhotoImport.swift
//  OpenHikes
//
//  Adding a photo to a hike, and taking one away again.
//
//  Adding writes the app's own copy first, then attaches and *saves* the row,
//  and only then reports success. A save the store refuses takes the row and
//  the file back, so the gallery never shows a picture the next launch has
//  forgotten. The copy in the user's photo library waits for that save: nothing
//  here can take it back, and it must not be all that survives an import the
//  app failed to keep. Its identifier is then recorded, so *Find Photos* does
//  not offer it back.
//
//  Deleting saves the detach before the files go. A kill between the two then
//  leaves an unclaimed file, which
//  ``OpenHikesModel/runLaunchSweeps(in:files:)`` sweeps in time. The
//  other order would leave a row pointing at pixels nothing can bring back.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import os
import SwiftData

nonisolated enum HikePhotoImport {
    /// Writes a capture's time and place into its bytes, or answers `nil`.
    typealias Stamp = @Sendable (Data, Date, CLLocationCoordinate2D?) -> Data?

    /// Stores image bytes and attaches them to `hike`. A returned photo is on
    /// disk in both halves, file and row.
    ///
    /// - Parameter writer: Files a second copy in the hiker's photo library.
    ///   Passed only for a frame from the camera, whose bytes are stamped
    ///   already, and only while ``SettingsSwitch/savePhotosToLibrary`` is on.
    /// - Parameter assetLocalIdentifier: The library asset these bytes were
    ///   copied out of, checked so the same picture is not attached to one hike
    ///   twice.
    /// - Parameter matchEvidence: How `coordinate` was arrived at, for a photo
    ///   out of the library. `nil` for one the app itself placed.
    /// - Parameter license: The open license a Wikimedia Commons photograph was
    ///   copied under. `nil` for everything else.
    /// - Parameter pinStillHolds: Asked last, once the bytes are on disk,
    ///   whether `coordinate` still describes the hike: an edit to the line can
    ///   land in any wait before it. `false` takes the attempt back, file and
    ///   all.
    /// - Returns: The stored photo, or `nil` when the bytes were not an image,
    ///   could not be written, the hike went away meanwhile, `pinStillHolds`
    ///   said no, or the store refused the save. A photo this hike already
    ///   holds for `assetLocalIdentifier` comes back as it is, which is a
    ///   success — see ``refiled(_:under:in:_:)`` for one picked for a place.
    @MainActor
    @discardableResult static func add(
        _ data: Data,
        to hike: Hike,
        coordinate: CLLocationCoordinate2D?,
        mirroredBy writer: (any PhotoLibraryWriting)? = nil,
        capturedAt: Date = .now,
        assetLocalIdentifier: String? = nil,
        matchEvidence: PhotoMatchEvidence? = nil,
        importedFromListingID: String? = nil,
        importedAuthorName: String? = nil,
        license: HikePhotoLicense? = nil,
        placeID: UUID? = nil,
        pinStillHolds: @MainActor () async -> Bool = { true },
        store: HikePhotoStore = .shared,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> HikePhoto? {
        // Asked before the bytes are written, so a repeat costs no file. The
        // picker shows no sign of what this app already has, so an overlapping
        // selection is ordinary.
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
        // Asked with the bytes on disk, so nothing is waited for between the
        // answer and the attach.
        guard await pinStillHolds() else {
            discardFiles([photo], from: store)
            return nil
        }
        // The hike can be deleted during the waits above. Writing to one that
        // has left the store succeeds and persists nothing, so its file goes
        // with it.
        guard hike.isAttached else {
            discardFiles([photo], from: store)
            return nil
        }
        // The scan and the picker can both reach one photograph, and only a
        // check after the waits sees the one that got there first.
        if let assetLocalIdentifier,
           let existing = hike.importedPhoto(forAsset: assetLocalIdentifier) {
            discardFiles([photo], from: store)
            return refiled(existing, under: placeID, in: hike, save)
        }
        // Only if the place is still there: a link to one that has gone would
        // file the photograph nowhere anybody can see.
        photo.placeID = placeID.flatMap { id in hike.trailPoints?.contains { $0.id == id } == true ? id : nil }
        hike.addPhoto(photo)
        // Committed here rather than left to the next autosave. A save the
        // store refuses would otherwise leave the picture on screen until the
        // next launch, and its file an orphan.
        guard persisted(
            hike,
            save,
            refusal: "Dropped a photo whose attach could not be saved"
        ) else {
            hike.removePhoto(id: photo.id)
            discardFiles([photo], from: store)
            return nil
        }
        if let writer {
            // Read back off the stored photo, so the copy in the user's library
            // makes the same claims about when and where it was taken. An
            // absent location is written as an absent one.
            let asset = await writer.save(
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

    /// Ties a mirrored photo to the copy the mirror made, so the next read of
    /// the library does not offer that copy back as a new photo.
    ///
    /// A store that refuses the link takes nothing back: the worst a lost link
    /// costs is that offer. `nil` when the hike or the photo went away during
    /// the mirror's `await`.
    ///
    /// The library can show its copy before the mirror returns. If the picker
    /// or a scan already attached it, the capture is kept with its metadata,
    /// taking over the import's place filing and what was sent of it, and the
    /// duplicate's files go only after its row's removal commits.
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
            let sets = ([linked] + duplicates).flatMap { $0.contributedInSubmissions ?? [] }
            if !sets.isEmpty { linked.contributedInSubmissions = Array(sets.uniqued()) }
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
            // The old rows still claim these files on disk, so they are kept
            // claimed in memory too, or a cleanup could delete them.
            hike.photos = photos
            return photos.first { $0.id == linked.id }
        }
        return linked
    }

    /// A photograph the hike already holds, picked again from a place's screen,
    /// which files it under the place. Picked again from anywhere else, it
    /// stays where it is.
    ///
    /// Committed like any attach. A save the store refuses puts it back where
    /// it was filed and answers `nil`.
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

    /// Encodes a frame straight off the camera, stamps it with the time and the
    /// place its row gets, then stores it as above. Stamped here, once, so that
    /// everything that hands on the stored file sends both.
    ///
    /// - Parameter capturedAt: Only the fallback. The frame's own shutter time
    ///   wins whenever the camera reported one, because a capture reaches here
    ///   only when the user accepts it in the review screen — see
    ///   ``CameraCaptureMetadata``.
    /// - Parameter stamp: The seam the stamp goes through, so a test can fail
    ///   it.
    @MainActor
    @discardableResult static func add(
        captured frame: CapturedFrame,
        to hike: Hike,
        coordinate: CLLocationCoordinate2D?,
        mirroredBy writer: (any PhotoLibraryWriting)?,
        capturedAt: Date = .now,
        placeID: UUID? = nil,
        store: HikePhotoStore = .shared,
        stamp: @escaping Stamp = { PhotoMetadataStamp.stamped($0, capturedAt: $1, coordinate: $2) },
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> HikePhoto? {
        let taken = frame.capturedAt ?? capturedAt
        guard let data = await encoded(
            frame,
            capturedAt: taken,
            coordinate: coordinate,
            stamp: stamp,
            in: store
        ) else { return nil }
        return await add(
            data,
            to: hike,
            coordinate: coordinate,
            mirroredBy: writer,
            capturedAt: taken,
            placeID: placeID,
            store: store,
            save: save
        )
    }

    /// Detaches one photo, persists the detach, and only then deletes its
    /// files. A save that fails puts the photo back: its file is still on disk,
    /// so it would return at the next launch anyway.
    ///
    /// - Returns: `false` when the store refused the detach and the photo is
    ///   back in the hike, which a gallery that moved off it has to know — see
    ///   ``PhotoViewerDeletion``. `true` once the detach is on disk, and for a
    ///   photo the hike did not hold.
    @MainActor
    @discardableResult static func remove(
        _ photo: HikePhoto,
        from hike: Hike,
        store: HikePhotoStore = .shared,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Bool {
        guard let removed = hike.removePhoto(id: photo.id) else { return true }
        // A saved route and a drawn trail bring Commons' photographs without
        // asking for them, and deleting the last one must not fetch them again.
        let wasAsked = hike.commonsPhotosAsked
        if removed.license != nil { hike.commonsPhotosAsked = true }
        guard persisted(
            hike,
            save,
            refusal: "Kept a photo whose removal could not be saved"
        ) else {
            hike.addPhoto(removed)
            hike.commonsPhotosAsked = wasAsked
            return false
        }
        discardFiles([removed], from: store)
        return true
    }

    /// Commits the store `hike` lives in, and reports whether the change is on
    /// disk. `true` for a hike with no context: nothing persisted the row, so
    /// nothing can bring it back.
    ///
    /// - Parameter refusal: What was done about a save that failed, for the
    ///   log.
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

    /// Erases files, fire-and-forget: a delete that fails costs disk space
    /// until a launch sweep takes them.
    ///
    /// The caller must have committed the rows' removal first — see
    /// ``remove(_:from:store:save:)`` for one photo and
    /// ``HikeDeletion/delete(_:store:workouts:deletedAt:save:)`` for a whole
    /// hike.
    @MainActor
    static func discardFiles(
        _ photos: [HikePhoto],
        from store: HikePhotoStore = .shared
    ) {
        discardFiles(photos.map(HikePhotoStore.PhotoFiles.init), from: store)
    }

    /// The same, from names snapshotted while the photos were still attached: a
    /// whole-hike deletion takes the rows out of the store with the hike.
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

    /// The frame's bytes with its time and place in them, or without when the
    /// stamp fails: there is no other copy of the picture.
    @concurrent
    private static func encoded(
        _ frame: CapturedFrame,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?,
        stamp: Stamp,
        in store: HikePhotoStore
    ) async -> Data? {
        guard let data = store.encode(frame.image) else { return nil }
        return stamp(data, capturedAt, coordinate) ?? data
    }

    @concurrent
    private static func erase(
        _ files: [HikePhotoStore.PhotoFiles],
        in store: HikePhotoStore
    ) async {
        store.remove(files)
    }
}
