//
//  TileCache+FileHelpers.swift
//  OpenHikes
//

import Foundation
import os

nonisolated extension TileCache {

    /// Which of the two disk tiers a file belongs to. Passed rather than read
    /// off the file's URL, because it decides whether age may delete the file.
    enum StorageTier: Sendable {
        /// `Caches`: a tile fetched to draw the map, which the OS may reclaim.
        case browsing
        /// `Application Support`: offline coverage a hike claims.
        case durable
    }

    func directory(for tier: StorageTier) -> URL {
        switch tier {
        case .browsing: directory
        case .durable: durableDirectory
        }
    }

    func allTileFiles(in directory: URL) -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [
                    .fileSizeKey,
                    .contentModificationDateKey,
                ]
            )
        } catch {
            logFileError(
                error,
                operation: "enumerate tile directory",
                url: directory
            )
            return []
        }
    }

    func fileSize(_ url: URL) -> Int64 {
        do {
            return Int64(
                try url.resourceValues(
                    forKeys: [.fileSizeKey]
                ).fileSize ?? 0
            )
        } catch {
            logFileError(
                error,
                operation: "read tile size",
                url: url
            )
            return 0
        }
    }

    /// The file's modification date, with no tier rules, and `nil` when it
    /// cannot be read, so that a comparison never invents an order out of a
    /// failed stat.
    ///
    /// The cached value is cleared first: a URL from a directory listing
    /// carries the date read during the walk.
    func modificationDate(of file: URL) -> Date? {
        var file = file
        file.removeAllCachedResourceValues()
        do {
            return try file.resourceValues(
                forKeys: [.contentModificationDateKey]
            ).contentModificationDate
        } catch {
            logFileError(
                error,
                operation: "read tile modification date",
                url: file
            )
            return nil
        }
    }

    /// The file's fetch date, or `nil` when there is no usable file. Tile files
    /// are written atomically, and only by a fresh response, so the
    /// modification date is the fetch date.
    ///
    /// **The tier decides what age may do.** A browsing tile past
    /// ``TileCache/tileExpirationInterval`` is deleted here and reported
    /// absent. A **durable** tile is coverage a hiker saved, so age never
    /// deletes it, here or anywhere: the bytes would be gone before anything
    /// had asked whether the phone has signal to replace them. Its date comes
    /// back as it stands, for the caller to pass through
    /// ``isExpired(_:referenceDate:)`` if it needs freshness.
    ///
    /// A durable file whose date cannot be read is `.distantPast`: present, and
    /// due for a refresh.
    func storedModificationDate(
        for file: URL,
        in tier: StorageTier,
        referenceDate: Date = Date()
    ) -> Date? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let modified = modificationDate(of: file)
        guard tier == .browsing else { return modified ?? .distantPast }
        guard let modified, !isExpired(modified, referenceDate: referenceDate) else {
            _ = removeItemIgnoringNotFound(
                at: file,
                operation: "remove unusable tile"
            )
            return nil
        }
        return modified
    }

    static func createDirectoryIfNeeded(at url: URL, excludeFromBackup: Bool = false) {
        do {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true
            )
            if excludeFromBackup {
                var mutable = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try mutable.setResourceValues(values)
            }
        } catch {
            logger.error(
                // swiftlint:disable:next line_length
                "Could not create tile directory \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    @discardableResult func removeItemIgnoringNotFound(
        at url: URL,
        operation: String
    ) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            guard !Self.isMissingFileError(error) else { return false }
            logFileError(error, operation: operation, url: url)
            return false
        }
    }

    /// The path is private because a tile's name is its square.
    func logFileError(
        _ error: Error,
        operation: String,
        url: URL
    ) {
        guard !Self.isMissingFileError(error) else { return }
        Self.logger.error(
            """
            Could not \(operation, privacy: .public): \(error.publicLogText, privacy: .public), \
            at \(url.path, privacy: .private)
            """
        )
    }

    static func isMissingFileError(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSCocoaErrorDomain else { return false }
        return nsError.code == NSFileNoSuchFileError
            || nsError.code == NSFileReadNoSuchFileError
    }

    func isExpired(_ storedAt: Date, referenceDate: Date = Date()) -> Bool {
        referenceDate.timeIntervalSince(storedAt) >= Self.tileExpirationInterval
    }
}
