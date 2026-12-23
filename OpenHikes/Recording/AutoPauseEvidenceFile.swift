//
//  AutoPauseEvidenceFile.swift
//  OpenHikes
//
//  Where a `DEBUG` build writes down every fix delivered and every change of
//  motion, in ``AutoPauseEvidence``'s format, for settling Auto-Pause's
//  thresholds through ``AutoPauseEvidence/replay(_:policy:)``.
//
//  The file stays in Application Support, where Xcode's Devices window can
//  download it; nothing sends it anywhere. It is kept open for the launch,
//  because a record comes with every fix of a walk.

#if DEBUG
import Foundation
import OpenHikesShared
import os
import Synchronization

nonisolated final class AutoPauseEvidenceFile: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "AutoPauseEvidence")
    private static let directoryName = "AutoPauseEvidence"
    private static let namePrefix = "evidence-"
    private static let nameSuffix = ".csv"
    /// How many earlier launches' files a launch leaves in place: the last few
    /// walks, and not a season of them.
    static let keptEarlierFiles = 4

    let url: URL
    /// Appends in the order the records were handed over, off the main thread:
    /// the recorder calls from its fix path.
    private let queue = SerialAsyncQueue()
    /// The file, open from the first record. Touched only by operations on
    /// ``queue``; the lock is what lets a `Sendable` class hold it.
    private let handle = Mutex<FileHandle?>(nil)

    /// One file a launch, named for when the launch began. `nil` when the
    /// directory cannot be made.
    init?(
        applicationSupport: URL? = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first,
        now: Date = .now
    ) {
        guard let applicationSupport else { return nil }
        let directory = applicationSupport.appendingPathComponent(Self.directoryName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let name = Int(now.timeIntervalSince1970)
        let file = directory.appendingPathComponent("\(Self.namePrefix)\(name)\(Self.nameSuffix)")
        url = file
        // First on the queue, so that it never counts this launch's file among
        // the earlier ones.
        queue.enqueue {
            Self.pruneEarlierFiles(in: directory, keeping: file)
        }
    }

    func append(_ record: AutoPauseEvidence.Record) {
        let line = AutoPauseEvidence.line(for: record) + "\n"
        queue.enqueue { [self] in
            write(Data(line.utf8))
        }
    }

    /// Waits until every record handed over so far is written.
    func flush() async {
        await queue.drain()
    }

    private func write(_ data: Data) {
        do {
            let target = try handle.withLock { held in
                if let held { return held }
                let opened = try Self.openForAppending(url)
                held = opened
                return opened
            }
            try target.write(contentsOf: data)
        } catch {
            Self.logger.error(
                "Auto-pause evidence could not be written: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private static func openForAppending(_ file: URL) throws -> FileHandle {
        if !FileManager.default.fileExists(atPath: file.path) {
            try Data().write(to: file)
        }
        let opened = try FileHandle(forWritingTo: file)
        try opened.seekToEnd()
        return opened
    }

    /// Deletes every evidence file but the newest ``keptEarlierFiles``, by the
    /// launch time in its name, leaving `current` alone. Only regular files: a
    /// directory under such a name would be deleted with everything in it.
    private static func pruneEarlierFiles(in directory: URL, keeping current: URL) {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey]
            )
        } catch {
            return
        }
        let earlier = entries
            .filter { $0.lastPathComponent != current.lastPathComponent }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .compactMap { entry in launchTime(ofFileNamed: entry.lastPathComponent).map { (url: entry, time: $0) } }
            .sorted { $0.time > $1.time }
        for old in earlier.dropFirst(keptEarlierFiles) {
            try? FileManager.default.removeItem(at: old.url)
        }
    }

    /// The seconds an evidence file is named for, or `nil` for a file that
    /// is not one, which is left alone.
    private static func launchTime(ofFileNamed name: String) -> Int? {
        guard name.hasPrefix(namePrefix), name.hasSuffix(nameSuffix) else { return nil }
        return Int(name.dropFirst(namePrefix.count).dropLast(nameSuffix.count))
    }
}
#endif
