//
//  WatchWalkQueue.swift
//  OpenHikesShared
//
//  The watch's finished walks that the phone has not confirmed yet, on disk. A
//  walk is on disk before anything is told it exists, and it leaves only on a
//  ``WatchWalkReceipt``.
//
//  The count and the order come from the file names, which carry when a walk
//  ended and its session. A walk is a whole recording, up to twelve thousand
//  fixes, so it is read only when it is about to be sent.
//
//  An actor, because writing and reading a walk encodes and decodes every fix,
//  and so that a receipt's removal can never land under the write it confirms.
//

import Foundation
import OSLog

/// The walks waiting for the phone, as the queue stood after one of its calls.
public struct WatchQueuedWalks: Sendable, Equatable {
    /// Oldest first, so that a link that closes mid-drain does not leave the
    /// older walk behind every time.
    public let sessionIDs: [UUID]
    /// Goes up with every change to the queue.
    public let revision: Int
    /// The file ``WatchWalkQueue/enqueue(_:)`` has just written, which can be
    /// sent without being read back. `nil` in every other answer.
    public internal(set) var written: URL?

    public var count: Int { sessionIDs.count }
    public var isEmpty: Bool { sessionIDs.isEmpty }

    /// Whether this describes the queue at least as late as `other` does.
    /// Answers are awaited from separate tasks and can resume out of order, and
    /// an earlier count would show a walk that has gone.
    public func isNewer(than other: Self?) -> Bool {
        guard let other else { return true }
        return revision >= other.revision
    }
}

public actor WatchWalkQueue {
    private static let logger = Logger(subsystem: "OpenHikesWatch", category: "Store")

    nonisolated public let directory: URL
    /// Every queued walk by session, listed the first time anything is asked. A
    /// walk that will not decode stays here, uncounted, so a fresh copy of it
    /// can replace its file.
    private var entries: [UUID: Entry] = [:]
    private var isIndexed = false
    private var revision = 0

    public init(directory: URL) {
        self.directory = directory
    }

    // MARK: Asking

    public func pending() -> WatchQueuedWalks {
        snapshot(of: index())
    }

    /// The file a walk is in, for sending. Read through first, or a file that
    /// is not a walk would cross again and again, and count as waiting for
    /// good.
    public func file(of sessionID: UUID) -> URL? {
        guard walk(sessionID) != nil, let entry = entries[sessionID] else { return nil }
        return url(of: entry.fileName)
    }

    /// Reads one walk.
    ///
    /// `nil` for a walk not on the queue, or one that cannot be read. One that
    /// reads but does not decode never will in this build, so it stops
    /// counting, but stays on disk for a build that can read it. One that
    /// cannot be read at all is kept, because that can pass.
    public func walk(_ sessionID: UUID) -> WatchRecordedWalk? {
        guard let entry = index()[sessionID], !entry.isUndecodable else { return nil }
        let url = url(of: entry.fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let walk = Self.decode(data, named: entry.fileName) else {
            entries[sessionID]?.isUndecodable = true
            revision += 1
            return nil
        }
        return walk
    }

    // MARK: Changing

    /// Puts a walk on the queue, and answers once it is on disk, or `nil` when
    /// the write failed.
    public func enqueue(_ walk: WatchRecordedWalk) -> WatchQueuedWalks? {
        var updated = index()
        // A session written again goes over the file it already has, in the one
        // atomic write. Written beside it, a process killed before the old one
        // was removed would leave both, and the next launch would keep
        // whichever it listed first. A copy already crossing stays whole.
        var entry = updated[walk.sessionID] ?? Entry(sessionID: walk.sessionID, endedAt: walk.endedAt)
        entry.isUndecodable = false
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // The phone decodes these bytes as they stand.
            try JSONEncoder().encode(walk).write(to: url(of: entry.fileName), options: .atomic)
        } catch {
            Self.logger.error(
                """
                \(entry.fileName, privacy: .public) could not be written: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return nil
        }
        updated[walk.sessionID] = entry
        entries = updated
        revision += 1
        var queued = snapshot(of: updated)
        queued.written = url(of: entry.fileName)
        return queued
    }

    /// Takes a walk off the queue, which only a receipt from the phone does.
    public func remove(_ sessionID: UUID) -> WatchQueuedWalks {
        var updated = index()
        if let entry = updated.removeValue(forKey: sessionID) {
            try? FileManager.default.removeItem(at: url(of: entry.fileName))
            entries = updated
            revision += 1
        }
        return snapshot(of: updated)
    }

    // MARK: The index

    private struct Entry {
        let sessionID: UUID
        let endMilliseconds: Int64
        let fileName: String
        var isUndecodable = false

        init(sessionID: UUID, endedAt: Date) {
            self.sessionID = sessionID
            endMilliseconds = Int64((endedAt.timeIntervalSince1970 * 1000).rounded(.down))
            fileName = "\(endMilliseconds)_\(sessionID.uuidString).json"
        }

        init?(parsing fileName: String) {
            guard fileName.hasSuffix(".json") else { return nil }
            let stem = fileName.dropLast(".json".count)
            let parts = stem.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let milliseconds = Int64(parts[0]),
                  let session = UUID(uuidString: String(parts[1]))
            else { return nil }
            sessionID = session
            endMilliseconds = milliseconds
            self.fileName = fileName
        }
    }

    private func index() -> [UUID: Entry] {
        if isIndexed { return entries }
        // Left unindexed when the listing fails, or its empty answer would hide
        // every walk until the next launch.
        let fileNames: [String]
        do {
            fileNames = try Self.fileNames(in: directory)
        } catch {
            Self.logger.error("The queue could not be listed: \(error.localizedDescription, privacy: .public)")
            return entries
        }
        var built: [UUID: Entry] = [:]
        for fileName in fileNames {
            guard let entry = Entry(parsing: fileName), built[entry.sessionID] == nil else { continue }
            built[entry.sessionID] = entry
        }
        entries = built
        isIndexed = true
        // A count from before the listing is not as late as this one.
        revision += 1
        return built
    }

    private func snapshot(of entries: [UUID: Entry]) -> WatchQueuedWalks {
        let ordered = entries.values.filter { !$0.isUndecodable }.sorted { lhs, rhs in
            lhs.endMilliseconds != rhs.endMilliseconds
                ? lhs.endMilliseconds < rhs.endMilliseconds
                : lhs.sessionID.uuidString < rhs.sessionID.uuidString
        }
        return WatchQueuedWalks(sessionIDs: ordered.map(\.sessionID), revision: revision)
    }

    // MARK: Files

    private func url(of fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// Throws when the directory is there and could not be listed, which is not
    /// the same answer as an empty queue.
    private static func fileNames(in directory: URL) throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        } catch CocoaError.fileReadNoSuchFile {
            // Nothing has been queued on this watch yet.
            return []
        }
    }

    /// Held to the version check the link applies, so a walk in another format
    /// is never offered to the phone.
    private static func decode(_ data: Data, named fileName: String) -> WatchRecordedWalk? {
        do throws(SharedPayloadReadFailure) {
            return try WatchRecordedWalk.decodeCurrentFormat(from: data)
        } catch {
            // A walk that will never reach the phone should be seen somewhere.
            logger.error(
                """
                \(fileName, privacy: .public) could not be read: \
                \(String(describing: error), privacy: .public)
                """
            )
            return nil
        }
    }
}
