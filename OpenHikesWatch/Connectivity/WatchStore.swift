//
//  WatchStore.swift
//  OpenHikesWatch
//
//  Everything the watch keeps between launches: the hiker's list of trails, the
//  trail it was last handed, the trails sent to it, the finished walks the
//  phone has not confirmed, and the journal of a recording in progress. On
//  disk, because watchOS evicts the app routinely and the phone may be out of
//  range when it launches again.
//
//  A finished walk exists nowhere else. It is written the moment the hiker
//  stops the recording or saves an interrupted one, before anything is sent,
//  and removed only on a ``WatchWalkReceipt``.
//
//  Each file is written with `.atomic`, or a process killed mid-write would
//  leave a walk that never decodes.
//

import Foundation
import OpenHikesShared
import os

struct WatchStore: Sendable {
    nonisolated private static let logger = Logger(subsystem: "OpenHikesWatch", category: "Store")

    private let directory: URL
    /// Finished walks waiting for the phone — see ``WatchWalkQueue``.
    let walks: WatchWalkQueue

    /// - Parameter directory: injectable, so that nothing but the app writes
    ///   into a real install's container.
    init(directory: URL? = nil) {
        let resolved = directory ?? Self.defaultDirectory()
        self.directory = resolved
        walks = WatchWalkQueue(directory: resolved.appendingPathComponent("outbound", isDirectory: true))
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL.temporaryDirectory
        return base.appendingPathComponent("OpenHikesWatch", isDirectory: true)
    }

    private var digestURL: URL { directory.appendingPathComponent("library.json") }
    private var trailURL: URL { directory.appendingPathComponent("trail.json") }

    // MARK: The library

    /// The trails the phone last sent, or an empty digest for a first launch or
    /// a file that does not read.
    func loadLibrary() -> WatchLibraryDigest {
        read(from: digestURL, WatchStoredFile.libraryDigest(from:)) ?? .empty
    }

    func save(_ digest: WatchLibraryDigest) {
        write(digest, to: digestURL)
    }

    // MARK: The trail

    /// The trail the watch was last handed. One at a time: the next replaces
    /// it, because nothing would bound a cache of every trail opened.
    func loadTrail() -> WatchTrailPackage? {
        read(from: trailURL, WatchStoredFile.trailPackage(from:))
    }

    func save(_ package: WatchTrailPackage) {
        write(package, to: trailURL)
    }

    // MARK: The trails sent from the phone

    /// One file a trail, named by its hike. The library bounds them: the watch
    /// keeps one only while the library lists it (`WatchSentTrailShelf`). Read
    /// one at a time, so a launch reads none.
    private var sentDirectory: URL { directory.appendingPathComponent("sent", isDirectory: true) }

    private func sentURL(_ hikeID: UUID) -> URL {
        sentDirectory.appendingPathComponent("\(hikeID.uuidString).json")
    }

    /// From the file names alone.
    func sentTrailIDs() -> [UUID] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sentDirectory.path)) ?? []
        return names.compactMap { name in
            guard name.hasSuffix(".json") else { return nil }
            return UUID(uuidString: String(name.dropLast(".json".count)))
        }
    }

    /// The copy kept of a sent trail, or `nil` for none or one this build
    /// cannot read.
    ///
    /// One that does not decode is deleted, because the watch asks the phone
    /// only for the trails it has no file of. One that could not be read at all
    /// is left, since that says nothing about what is in it.
    func loadSentTrail(_ hikeID: UUID) -> WatchTrailPackage? {
        let url = sentURL(hikeID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do throws(SharedPayloadReadFailure) {
            return try WatchStoredFile.trailPackage(from: data)
        } catch {
            Self.logger.error(
                "A sent trail could not be decoded and goes: \(String(describing: error), privacy: .public)"
            )
            removeSentTrail(hikeID)
            return nil
        }
    }

    func saveSent(_ package: WatchTrailPackage) {
        write(package, to: sentURL(package.hikeID))
    }

    func removeSentTrail(_ hikeID: UUID) {
        do {
            try FileManager.default.removeItem(at: sentURL(hikeID))
        } catch {
            Self.logger.error(
                "A sent trail could not be removed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    // MARK: The recording in progress

    /// The recording in progress: see ``WatchRecoveredRecording``. Beside the
    /// outbound queue and not in it, because ``walks`` must never read one.
    var recordingJournal: WatchRecordingJournalFile {
        WatchRecordingJournalFile(url: directory.appendingPathComponent("recording.jsonl"))
    }

    // MARK: Files

    /// Through the version check the link applies: see ``WatchStoredFile``.
    private func read<Value>(
        from url: URL,
        _ decode: (Data) throws(SharedPayloadReadFailure) -> Value
    ) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do throws(SharedPayloadReadFailure) {
            return try decode(data)
        } catch {
            // Said, because a file that never decodes is read again on every
            // launch.
            Self.logger.error(
                """
                \(url.lastPathComponent, privacy: .public) could not be read: \
                \(String(describing: error), privacy: .public)
                """
            )
            return nil
        }
    }

    private func write(_ value: some Encodable, to url: URL) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            Self.logger.error(
                """
                \(url.lastPathComponent, privacy: .public) could not be written: \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
    }
}
