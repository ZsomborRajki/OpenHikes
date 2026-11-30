//
//  TileCache+OldestFirst.swift
//  OpenHikes
//
//  The one deletion pass that every size bound on the disk tiers runs:
//  ``trimCache(claimedBy:limit:)`` for the browsing residue,
//  ``reclaimDurableBytes(forProviderID:protecting:byteCount:)`` for a
//  confirmed download, and the launch trim behind
//  ``enforceDurableByteLimits()``.
//
//  Each of them used to walk, sort and delete with its own copy of the same
//  loop, and the copies drifted: one logged a metadata read that failed and
//  the others swallowed it. So the walk that reads a tile's size and age, and
//  the loop that deletes oldest first through
//  ``removeTileInvalidatingToken(at:operation:)``, are written once here.
//  Which files a pass may take, how many bytes it is after and what it does
//  with the total afterwards stay the caller's, because those are what the
//  three passes are for.
//
//  Oldest by modification date, which for a tile is when it was fetched or
//  last re-fetched, so what goes is the ground the hiker has been away from
//  longest. A file whose date cannot be read sorts first, as `.distantPast`.
//

import Foundation

nonisolated extension TileCache {

    /// A tile file as a deletion pass weighs it: what it frees and how old it
    /// is, read once during the walk.
    struct AgedTileFile {
        let url: URL
        let size: Int64
        let modified: Date
    }

    /// Every tile file in `directories` whose name `includes` accepts, with
    /// its size and modification date.
    ///
    /// A metadata read that fails is logged and the file kept, at no size and
    /// as old as can be: it is still a file the pass may delete, and the
    /// deletion is what clears whatever went wrong with it.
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

    /// Deletes `files` oldest first until `byteCount` is freed, and returns
    /// the bytes freed: short of `byteCount` only when the files ran out.
    ///
    /// Each file goes through ``removeTileInvalidatingToken(at:operation:)``,
    /// because every pass that calls this can run while the map is drawing,
    /// and only a file this call removed counts toward what it freed. Disk
    /// only: a deleted tile still in memory draws until it is evicted there,
    /// which beats fetching the tiles on screen again.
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

    /// The durable tiles a reclaim for `providerID` may take: every style
    /// its quota covers (``providerIDs(sharingCeilingWith:)``), less the keys
    /// `protecting` names.
    ///
    /// The reclaim and its prediction,
    /// ``reclaimableDurableBytes(forProviderID:protecting:)``, both read
    /// this, so a download over the ceiling can count only on space the
    /// reclaim is able to free.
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
