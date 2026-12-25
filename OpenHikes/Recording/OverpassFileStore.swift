//
//  OverpassFileStore.swift
//  OpenHikes
//
//  How a directory of answers kept from Overpass, Wikimedia Commons or the
//  tile server behaves on disk. What each cache keeps, and why, is in its own
//  file's header.

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// What these on-disk caches share, whatever their files hold.
nonisolated enum OverpassCache {
    /// How long anything OpenStreetMap answered is trusted, in seconds: long
    /// enough to be worth keeping, and short enough that a trail since
    /// re-routed or a hut since demolished goes.
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    /// The extension of every file of these caches, and so what tells one from
    /// a staged write. A file named any other way is in no listing, and the
    /// trim deletes it an hour after it was written.
    static let fileExtension = "json"

    /// How long after it was last written a staged write is taken for the
    /// leftover of one that never finished, and deleted. A write here is done
    /// in well under a second. One the system suspended for longer loses its
    /// file, which is a miss like any other.
    static let stagedWriteLifetime: TimeInterval = 60 * 60

    /// The folder called `name` that a cache is kept in, or `nil` where the
    /// system gives none. In `Caches`, because everything in it can be fetched
    /// again, so the system may have the room.
    static func folder(_ name: String) -> URL? {
        FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent(name, isDirectory: true)
    }

    /// Whether `url` is one of the cache's own files, not a staged write.
    static func isCacheFile(_ url: URL) -> Bool {
        url.pathExtension == fileExtension
    }

    /// Deletes the oldest files in `directory` past `maximumFiles`, and the
    /// staged writes that never finished.
    ///
    /// Oldest by modification date: when a graph tile was last *written*, and
    /// when a file of an ``OverpassFileStore``, which re-stamps what it hands
    /// back, was last *used*. A staged write is not counted, or it would push a
    /// stored answer out.
    ///
    /// - Parameter oldestUse: Files dated before this go too, however few
    ///   there are. Left out by the trail graph's cache, which still serves a
    ///   copy past its lifetime.
    static func trim(
        _ directory: URL,
        keeping maximumFiles: Int,
        at now: Date,
        droppingUnusedSince oldestUse: Date = .distantPast
    ) {
        guard let listed = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        // `partitioned(by:)` answers (does not satisfy, satisfies).
        let (staged, files) = listed.partitioned(by: isCacheFile)
        let abandoned = now.addingTimeInterval(-stagedWriteLifetime)
        for url in staged {
            guard let written = modificationDate(of: url), written < abandoned else { continue }
            try? FileManager.default.removeItem(at: url)
        }
        let (used, unused) = files.partitioned { url in
            modificationDate(of: url).map { $0 < oldestUse } ?? false
        }
        for url in unused {
            try? FileManager.default.removeItem(at: url)
        }
        guard used.count > maximumFiles else { return }
        let dated = used.map { url in
            (url: url, date: modificationDate(of: url) ?? .distantPast)
        }
        let doomed = dated.min(count: used.count - maximumFiles) { $0.date < $1.date }
        for (url, _) in doomed {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

/// What one file of an ``OverpassFileStore`` holds: the value, and the moment
/// it was fetched. The property names are the file format of every cache here,
/// so renaming one empties them all.
nonisolated struct OverpassFileEntry<Value: Codable & Sendable>: Codable, Sendable {
    let fetchedAt: Date
    let value: Value
}

nonisolated extension OverpassFileEntry {
    /// What builds up to 1.8.1 filed the value under, each cache its own word.
    /// Reading them is the owner's decision, over what *Schema and migration
    /// policy* says of legacy decoding. They can go once a release that writes
    /// `value` has been out for longer than ``OverpassCache/lifetime``.
    private enum EarlierKey: String, CodingKey, CaseIterable {
        case bytes = "bytes"
        case page = "page"
        case place = "place"
        case trail = "trail"
    }

    init(from decoder: any Decoder) throws {
        let file = try decoder.container(keyedBy: CodingKeys.self)
        let earlier = try decoder.container(keyedBy: EarlierKey.self)
        fetchedAt = try file.decode(Date.self, forKey: .fetchedAt)
        if !file.contains(.value), let key = EarlierKey.allCases.first(where: earlier.contains) {
            value = try earlier.decode(Value.self, forKey: key)
        } else {
            value = try file.decode(Value.self, forKey: .value)
        }
    }
}

/// One directory of JSON files, one per thing a server answered, trusted for
/// ``OverpassCache/lifetime`` and kept to `maximumFiles` by dropping the least
/// recently used.
///
/// It needs no lock and is no actor, although its calls overlap on the same
/// files:
///
/// - **A file is replaced whole.** An `.atomic` write stages its bytes in a
///   file beside the target and renames it into place, so a reader gets the
///   old file or the new one.
/// - **A file that is gone counts as not stored.** Files are deleted by name,
///   so a read that finds one expired can take a fresh save with it, which
///   costs another request.
/// - **A staged write is told apart by its extension**
///   (``OverpassCache/fileExtension``). It is not hidden and it decodes, so a
///   listing that kept it would offer a value twice.
///
/// Every failure is silent: a caller that saves has its answer already, and
/// the next search asks the server again.
nonisolated struct OverpassFileStore<Value: Codable & Sendable>: Sendable {
    private let directory: URL
    private let maximumFiles: Int
    private let clock: @Sendable () -> Date

    init(directory: URL, maximumFiles: Int, clock: @escaping @Sendable () -> Date) {
        self.directory = directory
        self.maximumFiles = maximumFiles
        self.clock = clock
    }
}

// MARK: - One file at a time

nonisolated extension OverpassFileStore {
    /// The value filed under `name`, or `nil` for one that was never stored,
    /// cannot be read, or has expired. A hit is re-stamped as used.
    func value(named name: String) -> Value? {
        entry(named: name)?.value
    }

    /// The entry ``value(named:)`` reads, with when it was fetched.
    func entry(named name: String) -> OverpassFileEntry<Value>? {
        let url = fileURL(named: name)
        guard let stored = read(url) else { return nil }
        guard clock().timeIntervalSince(stored.fetchedAt) <= OverpassCache.lifetime else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        touch(url)
        return stored
    }

    /// Writes every entry down, replacing whatever was filed under its name,
    /// and trims once for the batch, because each trim lists the whole
    /// directory.
    func save(_ entries: [(name: String, value: Value)]) {
        guard !entries.isEmpty,
              (try? FileManager.default.createDirectory(
                  at: directory,
                  withIntermediateDirectories: true
              )) != nil
        else { return }
        let now = clock()
        for (name, value) in entries {
            let entry = OverpassFileEntry(fetchedAt: now, value: value)
            guard let data = try? JSONEncoder().encode(entry) else { continue }
            let url = fileURL(named: name)
            try? data.write(to: url, options: .atomic)
            // Stamped from the clock a read stamps with, so that the eviction
            // order never mixes it with the file system's.
            touch(url)
        }
        // A file unused for a lifetime has expired, and in a directory below
        // its ceiling nothing else would delete it.
        OverpassCache.trim(
            directory,
            keeping: maximumFiles,
            at: now,
            droppingUnusedSince: now.addingTimeInterval(-OverpassCache.lifetime)
        )
    }
}

// MARK: - What is already here, near there

nonisolated extension OverpassFileStore {
    /// Stored values standing within `area`, nearest its center first
    /// (``CommunitySearchArea/contains(_:)``). Every file is read, because
    /// nothing indexes them. Only what is handed back is re-stamped as used.
    ///
    /// - Parameter isWanted: Asked before the nearest `limit` are taken, so
    ///   that a value the caller would throw away takes no wanted one's place.
    func values(
        near area: CommunitySearchArea,
        limit: Int,
        at coordinate: (Value) -> CLLocationCoordinate2D,
        where isWanted: (Value) -> Bool = { _ in true }
    ) -> [Value] {
        guard limit > 0,
              let listed = try? FileManager.default.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: nil,
                  options: [.skipsHiddenFiles]
              )
        else { return [] }
        let files = listed.filter(OverpassCache.isCacheFile)

        let center = area.coordinate
        let now = clock()
        let within = files.compactMap { url -> (url: URL, value: Value, distance: Double)? in
            guard let stored = read(url),
                  now.timeIntervalSince(stored.fetchedAt) <= OverpassCache.lifetime,
                  isWanted(stored.value)
            else { return nil }
            let point = coordinate(stored.value)
            guard area.contains(point) else { return nil }
            let distance = RouteGeometry.distanceMeters(from: center, to: point)
            return (url: url, value: stored.value, distance: distance)
        }
        let nearest = within.min(count: limit) { $0.distance < $1.distance }
        for entry in nearest { touch(entry.url) }
        return nearest.map(\.value)
    }
}

// MARK: - Files

nonisolated private extension OverpassFileStore {
    func fileURL(named name: String) -> URL {
        directory.appendingPathComponent("\(name).\(OverpassCache.fileExtension)")
    }

    /// The entry in `url`, or `nil` for a file that is not there or cannot be
    /// read now, and for one that holds something else, which is deleted.
    func read(_ url: URL) -> OverpassFileEntry<Value>? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let stored = try? JSONDecoder().decode(OverpassFileEntry<Value>.self, from: data) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return stored
    }

    /// Stamps `url` as the most recently used.
    func touch(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.modificationDate: clock()],
            ofItemAtPath: url.path
        )
    }
}
