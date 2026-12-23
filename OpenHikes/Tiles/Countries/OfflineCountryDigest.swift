//
//  OfflineCountryDigest.swift
//  OpenHikes
//
//  The SHA-256 that `countries/manifest.json` gives each file:
//  `Scripts/offline-countries.sh` writes the figure with it, and
//  ``OfflineCountryStore`` checks a download against it.
//
//  Compiled by `Scripts/offline-countries.sh` too: CryptoKit and Foundation
//  only, `nonisolated` on every declaration.
//

import CryptoKit
import Foundation

nonisolated enum OfflineCountryDigest {
    static let chunkBytes = 8 * 1024 * 1024

    /// A pool for each chunk, because `FileHandle` hands one back autoreleased
    /// and nothing drains a task's thread until the task lets go of it: without
    /// one, every chunk of a country stays in memory until the last is hashed.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var isAtEnd = false
        while !isAtEnd {
            try autoreleasepool {
                guard let chunk = try handle.read(upToCount: chunkBytes), !chunk.isEmpty else {
                    isAtEnd = true
                    return
                }
                hasher.update(data: chunk)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
