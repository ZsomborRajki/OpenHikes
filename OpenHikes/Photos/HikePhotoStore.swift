//
//  HikePhotoStore.swift
//  OpenHikes
//
//  Where a hike's pictures live on disk, and the only place that reads or
//  writes them.
//
//  They are in Application Support and, unlike every other file the app keeps,
//  *not* excluded from backup: a tile can be downloaded again, and a photograph
//  of the walk cannot be made again from anything.
//
//  Every method decodes, encodes, enumerates or deletes, so every one is
//  off-main by contract, as in the tile pipeline.
//

import Algorithms
import CoreGraphics
import CoreLocation
import Foundation
import ImageIO
import OpenHikesData
import os
import Synchronization
import UIKit
import UniformTypeIdentifiers

/// Reads and writes the photo files behind ``HikePhoto``, and keeps the
/// gallery's thumbnails in memory.
///
/// `@unchecked Sendable` because `NSCache` is thread-safe and not declared
/// `Sendable`. Every other stored property is immutable or behind a `Mutex`.
nonisolated final class HikePhotoStore: @unchecked Sendable {
    /// The two files one photo occupies, by name, so the work on them can run
    /// off the main actor and outlive the model they were read from. See
    /// ``byteCount(of:)`` and ``remove(_:)``.
    struct PhotoFiles: Equatable, Sendable {
        /// The thumbnail tier is keyed by photo, and a deleted photo's entry
        /// goes with its files.
        let id: UUID
        let fileName: String
        let thumbnailFileName: String

        init(_ photo: HikePhoto) {
            id = photo.id
            fileName = photo.fileName
            thumbnailFileName = photo.thumbnailFileName
        }
    }

    /// The app's photographs, with Wikimedia Commons to download a saved copy's
    /// picture again from — none in a suite. See ``CommonsPhotoRefetch``.
    static let shared = HikePhotoStore(commons: CommonsPhotoRefetch.forThisLaunch())

    static let logger = Logger(subsystem: "OpenHikes", category: "HikePhotos")

    /// A stored gallery thumbnail, in pixels: its short edge, which fills the
    /// strip's tile and the pin's callout, is the one a 4:3 photograph has, for
    /// any but the longest panorama.
    static let thumbnailDetail = PhotoDetail(
        longEdge: thumbnailLongEdge,
        leastShortEdge: thumbnailLongEdge * 3 / 4,
        mostLongEdge: thumbnailLongEdge * 4
    )
    private static let thumbnailLongEdge = 512
    /// Longest edge the full-screen viewer decodes a 4:3 photograph to. A
    /// capture is bigger than any iPhone screen, and the difference is only
    /// memory.
    static let displayMaxPixelSize = 2688

    private static let directoryName = "HikePhotos"
    private static let thumbnailDirectoryName = "Thumbnails"
    private static let thumbnailQuality = 0.8
    /// Visually indistinguishable from the original, at about a third of the
    /// bytes.
    private static let captureQuality = 0.9
    /// Ceiling on the decoded bytes the thumbnail tier holds, and the limit
    /// that binds. A 4:3 thumbnail is held as a bitmap of about 0.75 MB, so this
    /// is about 42 of them, enough for a long strip, or a dozen panoramas. One
    /// decoded again costs 20 ms off the main thread.
    private static let thumbnailByteLimit = 32 * 1024 * 1024
    /// A backstop for very small images.
    private static let thumbnailCountLimit = 200

    /// Where the full-size files live. Internal so a test can inspect its own.
    let directory: URL
    private let thumbnailDirectory: URL
    /// Beside the photos, and not among them, where the sweep would find it.
    private let unclaimedWait: UnclaimedWait
    // swiftlint:disable:next legacy_objc_type
    private let thumbnails = NSCache<NSString, UIImage>()
    /// Where a Wikimedia Commons copy whose file is not here is downloaded
    /// again from, or `nil` for nowhere — see ``restore(_:)``.
    let commons: CommonsPhotoRefetch?
    /// The photographs ``remove(_:)`` has taken away this launch, which a
    /// download still on its way must not write back. Held under the same lock
    /// as that write, so a removal either comes after the file is there, and
    /// deletes it, or before, and keeps it from landing.
    private let removedIDs = Mutex<Set<UUID>>([])

    /// - Parameters:
    ///   - storageRoot: Overrides Application Support, so a suite gets its own
    ///     photo directory.
    ///   - commons: Where a saved Commons copy's picture is fetched again from.
    ///     `nil`, the default, fetches nothing.
    init(storageRoot: URL? = nil, commons: CommonsPhotoRefetch? = nil) {
        self.commons = commons
        let root = storageRoot
            ?? FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            )[0]
        directory = root.appendingPathComponent(
            Self.directoryName,
            isDirectory: true
        )
        thumbnailDirectory = directory.appendingPathComponent(
            Self.thumbnailDirectoryName,
            isDirectory: true
        )
        unclaimedWait = UnclaimedWait(file: root.appending(path: "UnclaimedPhotos.json"))
        thumbnails.totalCostLimit = Self.thumbnailByteLimit
        thumbnails.countLimit = Self.thumbnailCountLimit
    }

    // MARK: - Writing

    /// Writes `data` as the photo's file and returns the metadata, or `nil` if
    /// the bytes are not an image or could not be stored. The caller attaches
    /// it: a `@Model` must not be written from the thread this runs on.
    func store(
        _ data: Data,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?,
        origin: HikePhoto.Origin = .own
    ) -> HikePhoto? {
        assertOffMainThread("Photo storage must stay off the main thread")
        guard let format = ImageDataFormat.detect(in: data) else {
            Self.logger.error("Refused a photo whose bytes are not an image.")
            return nil
        }
        let photo = HikePhoto(
            capturedAt: capturedAt,
            pathExtension: format.pathExtension,
            coordinate: coordinate,
            assetLocalIdentifier: origin.assetLocalIdentifier,
            matchEvidence: origin.matchEvidence,
            importedFromListingID: origin.importedFromListingID,
            importedAuthorName: origin.importedAuthorName,
            license: origin.license
        )
        do {
            try createDirectories()
            try data.write(to: url(for: photo), options: .atomic)
        } catch {
            Self.logger.error(
                "Could not store a photo: \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
        return photo
    }

    /// JPEG bytes for a captured frame, with the camera's orientation baked
    /// into the pixels: the tag is honored by what reads through ImageIO and by
    /// nothing that reads the raw buffer.
    func encode(_ image: UIImage) -> Data? {
        assertOffMainThread("Photo encoding must stay off the main thread")
        guard let upright = image.imageOrientation == .up ? image : Self.turned(image) else { return nil }
        return upright.jpegData(compressionQuality: Self.captureQuality)
    }

    /// `image` redrawn the way it is seen, in its own color space and at 8 bits.
    /// A `UIGraphicsImageRenderer` makes a 64-bit bitmap in extended sRGB for a
    /// Display P3 frame, and `jpegData` cuts off what lies outside sRGB.
    private static func turned(_ image: UIImage) -> UIImage? {
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let context = [image.cgImage?.colorSpace, CGColorSpace(name: CGColorSpace.sRGB)].firstNonNil { space in
            space.flatMap { space in
                CGContext(
                    data: nil,
                    width: Int(size.width.rounded()),
                    height: Int(size.height.rounded()),
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                )
            }
        }
        guard let context else { return nil }
        // UIKit draws from the top down.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        image.draw(in: CGRect(origin: .zero, size: size))
        UIGraphicsPopContext()
        return context.makeImage().map { UIImage(cgImage: $0) }
    }

    /// Whether this device holds this photo's pixels. Mirroring carries the row
    /// and no file, so a good row can have nothing behind it here. Asked by
    /// ``HikePhotoLoader`` once a decode has come back empty — see
    /// ``PhotoUnavailability``.
    func hasImage(for photo: HikePhoto) -> Bool {
        assertOffMainThread("Photo file checks must stay off the main thread")
        return FileManager.default.fileExists(atPath: url(for: photo).path)
    }

    // MARK: - Reading

    func url(for photo: HikePhoto) -> URL {
        url(for: PhotoFiles(photo))
    }

    private func url(for file: PhotoFiles) -> URL {
        directory.appendingPathComponent(file.fileName, isDirectory: false)
    }

    private func thumbnailURL(for file: PhotoFiles) -> URL {
        thumbnailDirectory.appendingPathComponent(
            file.thumbnailFileName,
            isDirectory: false
        )
    }

    /// The gallery strip's image, rendered once to disk and then kept in
    /// memory: the strip is rebuilt every time the hike's screen appears, and
    /// downsampling a capture is the most expensive thing this file does.
    func thumbnail(for photo: HikePhoto) -> UIImage? {
        assertOffMainThread("Thumbnail decoding must stay off the main thread")
        // swiftlint:disable:next legacy_objc_type
        let key = photo.id.uuidString as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }

        let stored = thumbnailURL(for: PhotoFiles(photo))
        let kept = Self.decode(stored, Self.thumbnailDetail)
        if let kept, !Self.isBoundedByLongEdge(kept) {
            cacheThumbnail(kept, forKey: key)
            return kept
        }

        guard let image = Self.decode(url(for: photo), Self.thumbnailDetail) else { return kept }
        writeThumbnail(image, to: stored)
        cacheThumbnail(image, forKey: key)
        return image
    }

    // swiftlint:disable legacy_objc_type
    /// The single insertion point: `setObject(_:forKey:)` without a cost would
    /// exempt an entry from ``thumbnailByteLimit``.
    private func cacheThumbnail(_ image: UIImage, forKey key: NSString) {
        thumbnails.setObject(image, forKey: key, cost: TileCache.decodedByteCost(of: image))
    }
    // swiftlint:enable legacy_objc_type

    /// The viewer's image, decoded no larger than a screen can show.
    func displayImage(for photo: HikePhoto) -> UIImage? {
        assertOffMainThread("Photo decoding must stay off the main thread")
        return Self.decode(url(for: photo), PhotoDetail(longEdge: Self.displayMaxPixelSize))
    }

    /// A bounded JPEG copy of `photo`, written into `directory`, to publish.
    ///
    /// Re-encoded rather than copied, for two reasons. The public database's
    /// storage is one quota this app pays for, and an original is several
    /// megabytes. And an original's EXIF would hand over the device, the lens
    /// and the camera's own GPS fix, when the hiker agreed to publish where the
    /// *trail* is. `CGImageDestination` writes only the properties it is given,
    /// and it is given none.
    ///
    /// - Returns: The file written, or `nil` if the photo could not be read or
    ///   encoded. The caller owns the directory and deletes it.
    func exportCopy(
        of photo: HikePhoto,
        maxPixelSize: Int,
        quality: Double,
        named name: String,
        into directory: URL
    ) -> URL? {
        assertOffMainThread("Photo export must stay off the main thread")
        // The downsample bakes the orientation in, which a copy with no tags
        // needs — see ``encode(_:)``.
        guard let image = PhotoDownsampling.image(at: url(for: photo), maxPixelSize: maxPixelSize) else {
            Self.logger.error("Could not read a photo to share it.")
            return nil
        }

        let destinationURL = directory.appendingPathComponent(name, isDirectory: false)
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            Self.logger.error("Could not encode a photo to share it.")
            return nil
        }
        return destinationURL
    }

    /// The stored file itself, copied into `directory` under `name`, for an
    /// archive the hiker is taking away with them.
    ///
    /// **Byte for byte, the opposite of
    /// ``exportCopy(of:maxPixelSize:quality:named:into:)``.** This is the
    /// hiker's way of taking out photographs that otherwise live in one place,
    /// so nothing may be lost, and the EXIF travels with it, camera GPS
    /// included. ``HikeArchive`` is where that is said.
    ///
    /// - Returns: The file written, or `nil` when the photo is not on this
    ///   device or could not be copied. The caller owns the directory.
    func exportOriginal(
        of file: PhotoFiles,
        named name: String,
        into directory: URL
    ) -> URL? {
        assertOffMainThread("Photo export must stay off the main thread")
        let destination = directory.appendingPathComponent(name, isDirectory: false)
        do {
            try FileManager.default.copyItem(at: url(for: file), to: destination)
            return destination
        } catch {
            // Not an error: a photo added on another device has a row here and
            // no file — see ``PhotoUnavailability/notOnThisDevice``.
            Self.logger.notice(
                "Could not copy a photo into an archive: \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }

    /// What these photos cost on disk, thumbnails included. From names, because
    /// the caller's rows are read on the main actor and the files off it.
    func byteCount(of files: [PhotoFiles]) -> Int64 {
        assertOffMainThread("Photo measurement must stay off the main thread")
        return files.reduce(into: Int64(0)) { total, file in
            total += Self.fileSize(url(for: file))
            total += Self.fileSize(thumbnailURL(for: file))
        }
    }

    // MARK: - Deleting

    /// Removes these photos' files. Safe for a photo whose file is already
    /// gone.
    ///
    /// By name, because an erase comes after the save that takes the rows out
    /// of the store — see
    /// ``HikeDeletion/delete(_:store:workouts:deletedAt:save:)``.
    func remove(_ files: [PhotoFiles]) {
        assertOffMainThread("Photo deletion must stay off the main thread")
        removedIDs.withLock { $0.formUnion(files.map(\.id)) }
        for file in files {
            try? FileManager.default.removeItem(at: url(for: file))
            try? FileManager.default.removeItem(at: thumbnailURL(for: file))
            // swiftlint:disable:next legacy_objc_type
            thumbnails.removeObject(forKey: file.id.uuidString as NSString)
        }
    }

    /// Deletes files no ``HikePhoto`` has claimed for long enough, and returns
    /// how many went. A deletion the app was killed under leaves such files, and
    /// so does one made on another device. An import in flight has no claim yet
    /// either, because a photo is written before it is attached: the
    /// ``UnclaimedWait`` covers that too.
    ///
    /// - Parameter claimed: Every file name still spoken for, full-size and
    ///   thumbnail alike. Must be complete.
    @discardableResult func reclaimOrphans(claimedBy claimed: Set<String>, now: Date = .now) -> Int {
        assertOffMainThread("Photo reclamation must stay off the main thread")
        let unclaimed = [directory, thumbnailDirectory]
            .flatMap(Self.files(in:))
            .filter { !claimed.contains($0.lastPathComponent) }
        let due = unclaimedWait.over(for: Set(unclaimed.map(Self.nameInFolder)), at: now)
        var removed = 0
        for file in unclaimed where due.contains(Self.nameInFolder(file)) {
            if (try? FileManager.default.removeItem(at: file)) != nil { removed += 1 }
        }
        if removed > 0 {
            Self.logger.info("Reclaimed \(removed, privacy: .public) orphaned photo files.")
        }
        return removed
    }

    // MARK: - Files

    private static func files(in directory: URL) -> [URL] {
        let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        )
        return (entries ?? []).filter { entry in
            (try? entry.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        }
    }

    /// A JPEG and its thumbnail have one name, in two folders. Never the whole
    /// path, which changes when the app is updated.
    private static func nameInFolder(_ file: URL) -> String {
        file.pathComponents.suffix(2).joined(separator: "/")
    }

    private func createDirectories() throws {
        try FileManager.default.createDirectory(
            at: thumbnailDirectory,
            withIntermediateDirectories: true
        )
    }

    private func writeThumbnail(_ image: UIImage, to url: URL) {
        guard let data = image.jpegData(compressionQuality: Self.thumbnailQuality) else { return }
        try? createDirectories()
        try? data.write(to: url, options: .atomic)
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return Int64(size ?? 0)
    }

    /// Decodes as much as `detail` keeps, with the file's orientation applied.
    private static func decode(_ url: URL, _ detail: PhotoDetail) -> UIImage? {
        PhotoDownsampling.image(at: url, detail: detail).map { UIImage(cgImage: $0) }
    }

    /// Whether a stored thumbnail was bounded by its long edge alone, as 1.8.1
    /// did, and is made again where the photograph is here.
    private static func isBoundedByLongEdge(_ thumbnail: UIImage) -> Bool {
        max(thumbnail.size.width, thumbnail.size.height) == CGFloat(thumbnailDetail.longEdge)
            && min(thumbnail.size.width, thumbnail.size.height) < CGFloat(thumbnailDetail.leastShortEdge)
    }
}

// MARK: - Downloading again

/// What asking again for a photograph's file came to.
nonisolated enum PhotoRestore: Equatable, Sendable {
    /// Where the picture came from no longer offers it.
    case refused
    /// The file is on this device now.
    case restored
    /// It could not be had just now, and may be later.
    case unanswered
    /// Nothing can fetch this one: the hiker's own photograph, a launch that
    /// may not ask, or a photograph removed while its download was on its way.
    case unrestorable
}

nonisolated extension HikePhotoStore {
    /// Downloads a copy of a Wikimedia Commons photograph again, for a row
    /// whose file is not on this device, and keeps it under the row's own name.
    ///
    /// The one photograph that can come back: Commons still holds it, under the
    /// license the row carries. See ``CommonsPhotoRefetch``.
    @concurrent
    func restore(_ photo: HikePhoto) async -> PhotoRestore {
        guard photo.license != nil, let commons else { return .unrestorable }
        // A page that names no file on Commons is one nothing can ask about.
        guard let copy = CommonsCopy(photo) else { return .refused }
        switch await commons.picture(of: copy) {
        case .found(let data):
            return write(data, restoring: photo)
        case .refused:
            return .refused
        case .unanswered:
            return .unanswered
        }
    }

    /// Writes a downloaded picture under the name `photo` claims, unless the
    /// photograph was removed while it was on its way — see ``removedIDs``.
    /// Only bytes of the format that name says, because every reader goes by
    /// the name.
    private func write(_ data: Data, restoring photo: HikePhoto) -> PhotoRestore {
        assertOffMainThread("Photo storage must stay off the main thread")
        guard ImageDataFormat.detect(in: data)?.pathExtension == photo.pathExtension else {
            Self.logger.error("Refused a downloaded photo whose bytes are not the format it was saved in.")
            return .unanswered
        }
        return removedIDs.withLock { removed in
            guard !removed.contains(photo.id) else { return .unrestorable }
            do {
                try createDirectories()
                try data.write(to: url(for: photo), options: .atomic)
                return .restored
            } catch {
                Self.logger.error(
                    "Could not store a downloaded photo: \(error.localizedDescription, privacy: .public)"
                )
                return .unanswered
            }
        }
    }
}
