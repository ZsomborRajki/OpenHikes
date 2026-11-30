//
//  OfflineCountryDigest.swift
//  OpenHikes
//
//  The SHA-256 that `countries/manifest.json` gives each file, worked out in
//  one place for both sides of it: `Scripts/offline-countries.sh` writes the
//  figure with it, and ``OfflineCountryStore`` checks a download against it.
//  Two copies had already drifted, the tool's without the pool below.
//
//  The tool compiles this file as it stands, so it imports CryptoKit and
//  Foundation and nothing of the app's, and says `nonisolated`.
//

import CryptoKit
import Foundation

/// The SHA-256 a manifest gives each file, worked out a few megabytes at a
/// time.
nonisolated enum OfflineCountryDigest {
    static let chunkBytes = 8 * 1024 * 1024

    /// A pool for each chunk, because `FileHandle` hands one back
    /// autoreleased and nothing on a task's thread drains until the task
    /// lets go of it: without one, every chunk read was still in memory when
    /// the last was hashed, which for a country is gigabytes.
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
