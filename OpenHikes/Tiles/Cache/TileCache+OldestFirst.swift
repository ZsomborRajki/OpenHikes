//
//  TileCache+OldestFirst.swift
//  OpenHikes
//
//  The one deletion pass behind every size bound on the disk tiers:
//  ``trimCache(claimedBy:limit:)``,
//  ``reclaimDurableBytes(forProviderID:protecting:byteCount:)`` and
//  ``enforceDurableByteLimits()``. Which files a pass may take, how many bytes
//  it is after and what it does with the total stay the caller's.
//
//  Oldest by modification date, which is when a tile was last fetched, so what
//  goes is the ground the hiker has been away from longest.
//

import Foundation

nonisolated extension TileCache {

    /// A tile file as a deletion pass weighs it, read once during the walk.
    struct AgedTileFile {
        let url: URL
        let size: Int64
        let modified: Date
    }

    /// Every tile file in `directories` whose name `includes` accepts. One
    /// whose metadata cannot be read is kept at no size and `.distantPast`, so
    /// the pass deletes it first.
    func agedTileFiles(
        in directories: [URL],
        where includes: (_ name: String) -> Bool
    ) -> [AgedTileFile] {
        var files: [AgedTileFile] = []
        for directory in directories {
            for file in allTileFiles(in: directory) where includes(file.lastPathComponent) {
                let values: URLResourceValues?
                do {
                    values = try file.resourceValues(
                        forKeys: [.fileSizeKey, .contentModificationDateKey]
                    )
                } catch {
                    logFileError(error, operation: "read tile metadata", url: file)
                    values = nil
                }
                files.append(AgedTileFile(
                    url: file,
                    size: Int64(values?.fileSize ?? 0),
                    modified: values?.contentModificationDate ?? .distantPast
                ))
            }
        }
        return files
    }

    /// Deletes `files` oldest first until `byteCount` is freed, and returns the
    /// bytes freed: short of it only when the files ran out.
    ///
    /// Each goes through ``removeTileInvalidatingToken(at:operation:)``,
    /// because every pass can run while the map is drawing. Disk only: a
    /// deleted tile still in memory draws until it is evicted there.
    func removeOldestFirst(
        _ files: [AgedTileFile],
        freeing byteCount: Int64,
        operation: String
    ) -> Int64 {
        var freed: Int64 = 0
        for file in files.sorted(by: { $0.modified < $1.modified }) {
            guard freed < byteCount else { break }
            guard removeTileInvalidatingToken(at: file.url, operation: operation) else { continue }
            freed += file.size
        }
        return freed
    }

    /// The durable tiles a reclaim for `providerID` may take: every style its
    /// quota covers, less the keys `protecting` names. The reclaim and its
    /// prediction both read this, so a download counts only on space a reclaim
    /// can free.
    func reclaimCandidates(
        forProviderID providerID: String,
        protecting protectedKeys: Set<String>
    ) -> [AgedTileFile] {
        let scope = Self.providerIDs(sharingCeilingWith: providerID)
        let protectedNames = Set(protectedKeys.map(diskName(for:)))
        return agedTileFiles(in: [durableDirectory]) { name in
            Self.providerID(forDiskName: name).map(scope.contains) == true
                && !protectedNames.contains(name)
        }
    }
}
