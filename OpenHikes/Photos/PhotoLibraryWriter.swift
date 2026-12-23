//
//  PhotoLibraryWriter.swift
//  OpenHikes
//
//  The opt-in second copy: a photo taken in OpenHikes also landing in the
//  system photo library.
//
//  It asks for `.addOnly`, which gives no ability to read the library, and asks
//  on the first photo saved after the setting is turned on. That is also why
//  there is no "OpenHikes" album: finding or creating one needs read access to
//  the whole library.
//
//  The capture time and the trail coordinate go onto the asset *and* into the
//  file — see ``PhotoMetadataStamp`` for why both.
//

import CoreLocation
import Foundation
import os
import Photos
import Synchronization

/// Filing a copy of a photo in the system library. A protocol because the
/// authorization prompt cannot be answered from a test, and a suite must not
/// write into the library of the machine running it.
protocol PhotoLibraryWriting: Sendable {
    /// Adds `data` to the library, with the moment and the place the app knows
    /// it was taken.
    ///
    /// - Parameter coordinate: `nil` when the app has no position for this
    ///   photograph. The date is still recorded.
    /// - Returns: The local identifier of the asset the library created, by
    ///   which the app knows this copy when it next reads the library, or `nil`
    ///   if permission was refused or the write failed. The caller has already
    ///   stored its own copy.
    ///
    /// `@concurrent`, and on the requirement so that no conformance or stub can
    /// run it on the main actor. A bare `nonisolated async` function would run
    /// on its caller's, PhotoKit's daemon handshake included. And a change
    /// block formed in a main-actor body is main-actor isolated, while PhotoKit
    /// runs it on a queue of its own, where Swift's isolation check traps.
    @concurrent
    @discardableResult func save(
        _ data: Data,
        fileExtension: String,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?
    ) async -> String?
}

nonisolated struct PhotoLibraryWriter: PhotoLibraryWriting {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "PhotoLibrary"
    )

    @concurrent
    @discardableResult func save(
        _ data: Data,
        fileExtension: String,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?
    ) async -> String? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            Self.logger.notice("Photo library save skipped: add-only access not granted.")
            return nil
        }

        // The original bytes rather than a failed save: a copy with no EXIF is
        // better than none, and the asset's own date and location are set below
        // regardless.
        let bytes = PhotoMetadataStamp.stamped(
            data,
            capturedAt: capturedAt,
            coordinate: coordinate
        ) ?? data
        // The placeholder is the only moment the created asset's identity is
        // offered, and add-only access is enough to be told it. Through a lock,
        // because PhotoKit runs the change block on its own queue.
        let created = Mutex<String?>(nil)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let creation = PHAssetCreationRequest.forAsset()
                let identifier = creation.placeholderForCreatedAsset?.localIdentifier
                created.withLock { $0 = identifier }
                // What the Photos app indexes, and the half that still lands if
                // the stamp above could not rewrite the file.
                creation.creationDate = capturedAt
                if let coordinate {
                    creation.location = CLLocation(
                        latitude: coordinate.latitude,
                        longitude: coordinate.longitude
                    )
                }
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "OpenHikes-\(UUID().uuidString).\(fileExtension)"
                creation.addResource(with: .photo, data: bytes, options: options)
            }
            return created.withLock { $0 }
        } catch {
            Self.logger.error(
                "Photo library save failed: \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }
}
