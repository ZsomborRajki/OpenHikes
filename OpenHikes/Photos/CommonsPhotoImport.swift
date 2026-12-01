//
//  CommonsPhotoImport.swift
//  OpenHikes
//
//  One Wikimedia Commons photograph copied onto a hike, credited.
//
//  What a drawn trail's save (``TrailDraftPhotoHandOff``) and a hike's first
//  open (``HikeCommonsPhotos``) both do with a photograph they found, written
//  once. What each copy is stamped with is owed by the licence rather than
//  chosen: the author on ``HikePhoto/importedAuthorName``, the licence and its
//  links on ``HikePhoto/license`` (which alone keeps it from ever being
//  published, since ``HikePhoto/isOwn`` refuses any photograph with one), and
//  ``PhotoMatchEvidence/place`` for a pin worked out from the camera.
//
//  ``CommunityImport`` copies a listing's photographs its own way: those come
//  in three sets, and only one of them is from Commons.
//

import Foundation
import OpenHikesData
import SwiftData

enum CommonsPhotoImport {
    /// Copies `photo` onto `hike`, unless the hike already holds it or has
    /// left its store.
    ///
    /// *Already holds* is by Commons page, so a trail saved again, or a
    /// search that lands a photograph twice, never gains a second copy.
    ///
    /// - Parameter pinStillHolds: Asked once the file is written and before
    ///   the photograph is attached, whether its pin, worked out from the
    ///   line, still describes the hike — see ``HikePhotoImport``. `false`
    ///   takes the attempt back.
    /// - Returns: `false` only for a photograph not copied for a reason of
    ///   its own: its downloaded file could not be read, `pinStillHolds` said
    ///   no, or the store or the save refused it. One already held, and a
    ///   hike that has gone, are `true`, because there is nothing more to do
    ///   for either.
    @discardableResult static func add(
        _ photo: CommonsPhoto,
        to hike: Hike,
        pinStillHolds: @MainActor () async -> Bool = { true },
        store: HikePhotoStore = .shared,
        libraryWriter: any PhotoLibraryWriting = PhotoLibraryWriter(),
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Bool {
        // Asked before the read and again after it: the hike can be deleted
        // while the file is read, and writing to a detached row keeps nothing.
        guard hike.isAttached, !holds(photo, hike) else { return true }
        guard let data = await read(photo.fileURL) else { return false }
        guard hike.isAttached, !holds(photo, hike) else { return true }
        let stored = await HikePhotoImport.add(
            data,
            to: hike,
            coordinate: photo.pin.coordinate,
            // Never the hiker's setting: it is somebody else's picture.
            savesToPhotoLibrary: false,
            capturedAt: photo.pin.capturedAt,
            matchEvidence: .place,
            importedAuthorName: photo.credit.author,
            license: photo.credit.license,
            pinStillHolds: pinStillHolds,
            store: store,
            libraryWriter: libraryWriter,
            save: save
        )
        return stored != nil
    }

    /// Whether `hike` already holds a copy of `photo`, by its Commons page.
    private static func holds(_ photo: CommonsPhoto, _ hike: Hike) -> Bool {
        let page = photo.credit.license.sourceURL
        return hike.photos.contains { $0.license?.sourceURL == page }
    }

    /// Reads a downloaded file off the main actor — see
    /// ``CommunityImport``'s own `readFile(at:)`.
    @concurrent
    nonisolated private static func read(_ url: URL) async -> Data? {
        try? Data(contentsOf: url, options: .mappedIfSafe)
    }
}
