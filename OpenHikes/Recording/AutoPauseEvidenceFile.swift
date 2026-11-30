//
//  AutoPauseEvidenceFile.swift
//  OpenHikes
//
//  Where a `DEBUG` build writes down what its recordings were shown: one
//  line for every fix delivered and every change of motion, in
//  ``AutoPauseEvidence``'s format.
//
//  Auto-Pause's radius and minutes are a first guess (#1470). A few real
//  stops recorded with a debug build, read here and replayed through
//  ``AutoPauseEvidence/replay(_:policy:)``, are what they are to be settled
//  from. The file stays on the device, in Application Support, where the
//  app's container can be downloaded from Xcode's Devices window; nothing
//  sends it anywhere, and a release build has none.
//
//  The file is opened at the first record and kept open until the process
//  ends, because a record comes with every fix for the whole of a walk, and
//  opening, seeking and closing for each one was four file-system calls
//  where one write does. Each launch that records starts a file of its own,
//  so a launch keeps only the newest few before it (`keptEarlierFiles`): a
//  development phone carried for a season would otherwise keep every walk's,
//  in its backups too.
//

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
    /// How many earlier launches' files a launch leaves in place. Enough for
    /// the last few walks to be downloaded after the fact, and few enough
    /// that a season of them never piles up.
    static let keptEarlierFiles = 4

    let url: URL
    /// Appends in the order the records were handed over, off the main
    /// thread: the recorder calls from its fix path.
    private let queue = SerialAsyncQueue()
    /// The file, open from the first record until the process ends. Touched
    /// only by operations on ``queue``, which run one at a time; the lock is
    /// what lets a `Sendable` class hold it.
    private let handle = Mutex<FileHandle?>(nil)

    /// One file a launch, named for when the launch began. `nil` when the
    /// directory cannot be made, which costs a debug build its evidence and
    /// nothing else.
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
        // First on the queue, so it is done before this launch's file exists
        // and never counts it among the earlier ones; off the main thread,
        // because it lists a directory.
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

    /// Deletes every evidence file but the newest ``keptEarlierFiles``, by
    /// the launch time in its name, leaving `current` alone. Only a regular
    /// file is one: a directory under such a name would otherwise take a
    /// kept file's place, or be deleted with everything in it.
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
