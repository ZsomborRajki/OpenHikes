//
//  CommonsPhotoImport.swift
//  OpenHikes
//
//  One Wikimedia Commons photograph copied onto a hike, for a drawn trail's
//  save (``TrailDraftPhotoHandOff``) and a hike's first open
//  (``HikeCommonsPhotos``). What its license asks for goes with it: the author
//  on ``HikePhoto/importedAuthorName``, and the license and its links on
//  ``HikePhoto/license``, which alone keeps the copy from being published.
//

import Foundation
import OpenHikesData
import SwiftData

enum CommonsPhotoImport {
    /// Copies `photo` onto `hike`, unless the hike has left its store or holds
    /// one from the same Commons page: a trail can be saved again, and a search
    /// can land a photograph twice.
    ///
    /// - Parameter pinStillHolds: Asked by ``HikePhotoImport`` once the file is
    ///   written: `false` takes the attempt back.
    /// - Returns: `false` for a photograph that was not copied. One already
    ///   held, and a hike that has gone, are `true`: nothing is left to do.
    @discardableResult static func add(
        _ photo: CommonsPhoto,
        to hike: Hike,
        pinStillHolds: @MainActor () async -> Bool = { true },
        store: HikePhotoStore = .shared,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Bool {
        // Asked again after the read: the hike can be deleted meanwhile, and a
        // detached row keeps nothing.
        guard hike.isAttached, !holds(photo, hike) else { return true }
        guard let data = await read(photo.fileURL) else { return false }
        guard hike.isAttached, !holds(photo, hike) else { return true }
        let stored = await HikePhotoImport.add(
            data,
            to: hike,
            coordinate: photo.pin.coordinate,
            capturedAt: photo.pin.capturedAt,
            matchEvidence: .place,
            importedAuthorName: photo.credit.author,
            license: photo.credit.license,
            pinStillHolds: pinStillHolds,
            store: store,
            save: save
        )
        return stored != nil
    }

    private static func holds(_ photo: CommonsPhoto, _ hike: Hike) -> Bool {
        let page = photo.credit.license.sourceURL
        return hike.photos.contains { $0.license?.sourceURL == page }
    }

    @concurrent
    nonisolated private static func read(_ url: URL) async -> Data? {
        try? Data(contentsOf: url, options: .mappedIfSafe)
    }
}
