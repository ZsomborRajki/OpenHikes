//
//  HikeArchive.swift
//  OpenHikes
//
//  A hike and its photographs as one `.zip`, beside ``GPXExport``'s plain
//  `.gpx`, which cannot carry pixels:
//
//      Thumsee Loop-2026-06-12.zip
//      └── Thumsee Loop-2026-06-12/
//          ├── Thumsee Loop-2026-06-12.gpx
//          ├── Credits.txt        (only with a Commons copy)
//          └── Photos/
//              ├── photo-1.jpeg
//              └── photo-2.heic
//
//  - The originals travel, EXIF and GPS included: this is the hiker's own
//    copy, not a publication.
//  - The files are copied before the `.gpx` is written, so that a `<link>`
//    names only a picture that is there. One this device does not hold keeps
//    its waypoint and loses the link.
//  - A Commons copy's credit goes into its file, into `Credits.txt` and into
//    its waypoint, because each can be separated from the others.
//

import CoreLocation
import CoreTransferable
import Foundation
import OpenHikesData
import os
import UniformTypeIdentifiers

/// One hike's files, ready to be written and zipped. A `Sendable` snapshot, as
/// ``GPXExport/Track`` is.
nonisolated struct HikeArchive: Sendable {
    struct Photograph: Sendable {
        var files: HikePhotoStore.PhotoFiles
        /// Inside `Photos/`.
        var fileName: String
        /// `nil` for an unanchored photograph, which is in the zip and not in the
        /// `.gpx`, where a `<wpt>` has to have a position.
        var coordinate: CLLocationCoordinate2D?
        var capturedAt: Date
        /// `nil` for every photograph but a Commons copy.
        var credit: CommonsPhotoCredit?
    }

    /// Its own ``GPXExport/Track/photographs`` are empty: ``stage(_:in:store:)``
    /// writes the waypoints from ``photographs``, once it knows which files are
    /// on this device.
    var track: GPXExport.Track
    /// In ``Hike/orderedPhotos`` order, so that the numbers in their names follow
    /// the gallery's.
    var photographs: [Photograph]

    /// The name of the zip, of the folder inside it and of the `.gpx`.
    var stem: String { GPXExport.archiveStem(for: track) }
}

nonisolated extension HikeArchive {
    static let photoDirectoryName = "Photos"
    static let creditsFileName = "Credits.txt"

    /// Builds the archive on disk and returns the `.zip`. Staged under
    /// ``GPXExport/stagingDirectory``, so that a later share's purge sweeps an
    /// abandoned one too.
    @concurrent
    static func write(
        _ archive: HikeArchive,
        store: HikePhotoStore = .shared
    ) async throws -> URL {
        assertOffMainThread("Archiving a hike must stay off the main thread")
        let directory = GPXExport.stagingDirectory
        StagedFiles.purge(in: directory, before: .now - StagedFiles.shareLifetime)

        let staged = directory.appending(
            path: UUID().uuidString,
            directoryHint: .isDirectory
        )
        let root = try stage(archive, in: staged, store: store)
        return try zip(root, named: "\(archive.stem).zip", into: staged)
    }

    /// Builds the folder that goes inside the zip, and returns it. Apart from
    /// the zipping, because a hosted test has no `unzip` to look inside one with.
    static func stage(
        _ archive: HikeArchive,
        in directory: URL,
        store: HikePhotoStore = .shared
    ) throws -> URL {
        assertOffMainThread("Archiving a hike must stay off the main thread")
        let stem = archive.stem
        let root = directory.appending(path: stem, directoryHint: .isDirectory)
        let photoDirectory = root.appending(
            path: photoDirectoryName,
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(
            at: photoDirectory,
            withIntermediateDirectories: true
        )

        // The copies before the markup: see this file's header.
        var track = archive.track
        var credits: [String] = []
        track.photographs = archive.photographs.compactMap { photograph in
            let copy = store.exportOriginal(
                of: photograph.files,
                named: photograph.fileName,
                into: photoDirectory
            )
            let href = "\(photoDirectoryName)/\(photograph.fileName)"
            if let copy, let credit = photograph.credit {
                writeCredit(credit, into: copy)
                credits.append("\(href)\n\(credit.notice)")
            }
            guard let coordinate = photograph.coordinate else { return nil }
            return GPXExport.Photograph(
                coordinate: coordinate,
                capturedAt: photograph.capturedAt,
                linkHref: copy != nil ? href : nil,
                credit: photograph.credit
            )
        }

        let document = root.appending(path: "\(stem).gpx", directoryHint: .notDirectory)
        try GPXExport.data(for: track).write(to: document, options: .atomic)
        if !credits.isEmpty {
            try Data((credits.joined(separator: "\n\n") + "\n").utf8).write(
                to: root.appending(path: creditsFileName, directoryHint: .notDirectory),
                options: .atomic
            )
        }
        return root
    }

    /// Rewrites the copy at `url` with `credit` in its own metadata. One that
    /// cannot take it stays as it was: unlike a photograph shared alone, it
    /// travels beside ``creditsFileName``, which names it either way.
    private static func writeCredit(_ credit: CommonsPhotoCredit, into url: URL) {
        guard let original = try? Data(contentsOf: url),
              let credited = PhotoMetadataStamp.credited(original, with: credit)
        else { return }
        do {
            try credited.write(to: url, options: .atomic)
        } catch {
            HikePhotoStore.logger.notice(
                "Could not credit a photo in an archive: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    /// Zips `folder` with `.forUploading`, the system's own zip, which needs no
    /// dependency and archives the folder rather than its loose contents.
    ///
    /// The archive is temporary and is deleted when the accessor returns, so it
    /// has to be moved out *inside* the block.
    private static func zip(
        _ folder: URL,
        named name: String,
        into directory: URL
    ) throws -> URL {
        let destination = directory.appending(path: name, directoryHint: .notDirectory)
        var coordinationError: NSError?
        var moveError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: folder,
            options: [.forUploading],
            error: &coordinationError
        ) { archived in
            do {
                try FileManager.default.moveItem(at: archived, to: destination)
            } catch {
                moveError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let moveError { throw moveError }
        return destination
    }
}

// MARK: - Reading the hike

@MainActor
extension HikeArchive {
    /// Reads `hike` where its SwiftData context lives. `route` and
    /// `placeAnchors` are the ones the hike's screen holds: see
    /// ``GPXExport/Track/init(hike:route:placeAnchors:)``.
    init(hike: Hike, route: [RouteCoordinate], placeAnchors: [UUID: TrailPlaceAnchor] = [:]) {
        var track = GPXExport.Track(hike: hike, route: route, placeAnchors: placeAnchors)
        track.photographs = []
        self.init(
            track: track,
            photographs: hike.orderedPhotos.enumerated().map { index, photo in
                Photograph(
                    files: HikePhotoStore.PhotoFiles(photo),
                    fileName: "photo-\(index + 1).\(photo.pathExtension)",
                    coordinate: photo.coordinate,
                    capturedAt: photo.capturedAt,
                    credit: CommonsPhotoCredit(photo)
                )
            }
        )
    }
}

// MARK: - Sharing

/// The share sheet's view of a hike and its pictures. Beside ``HikeGPXFile``
/// rather than in its place, because no GPX reader opens a `.zip`.
nonisolated struct HikeArchiveFile: Transferable, Sendable {
    let archive: HikeArchive

    /// The file and nothing beside it, for the reason ``HikeGPXFile`` gives.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { file in
            SentTransferredFile(try await HikeArchive.write(file.archive))
        }
        .suggestedFileName { "\($0.archive.stem).zip" }
    }
}
