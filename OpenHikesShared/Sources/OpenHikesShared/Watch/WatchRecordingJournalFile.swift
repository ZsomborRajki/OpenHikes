//
//  WatchRecordingJournalFile.swift
//  OpenHikesShared
//
//  The one file a watch recording's journal lives in.
//
//  A watch has one recording at a time, so a new header replaces whatever was
//  here. ``WatchRecordingRecovery`` is asked first, so that no recording starts
//  over a journal the hiker has not answered for.
//

import Foundation
import OSLog

public struct WatchRecordingJournalFile: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Starts a fresh journal for a new recording. `.atomic`, so the file is
    /// the old journal or the new one, never half a header.
    public func begin(_ header: WatchRecordingJournalHeader) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try WatchRecordingJournalEntry.began(header).line().write(to: url, options: .atomic)
    }

    /// Appends lines to the journal ``begin(_:)`` started, and refuses to
    /// create a missing file, because no recovery reads a journal without a
    /// header.
    ///
    /// A write that throws is cut back to where it started. Half a batch left
    /// on disk would be a torn line with the retry after it, and a recovery
    /// stops at the first line that does not decode.
    public func append(_ entries: [WatchRecordingJournalEntry]) throws {
        guard !entries.isEmpty else { return }
        // Opened before anything is encoded: with no file the writer retries at
        // every line, and would encode a growing backlog only to be refused.
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var data = Data()
        for entry in entries { data.append(try entry.line()) }
        let end = try handle.seekToEnd()
        do {
            try handle.write(contentsOf: data)
        } catch {
            try? handle.truncate(atOffset: end)
            throw error
        }
    }

    /// The recording this journal holds, with a torn tail cut off so that the
    /// next ``append(_:)`` lands after a whole line, or `nil` when there is
    /// none.
    ///
    /// Throws when the journal is there and could not be read. Taken for none,
    /// it would let Start write over what may be the only copy of a walk.
    public func recover() throws -> WatchRecoveredRecording? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        guard let (recording, validByteCount) = WatchRecoveredRecording.replaying(data) else { return nil }
        if validByteCount < data.count,
           let handle = try? FileHandle(forWritingTo: url) {
            try? handle.truncate(atOffset: UInt64(validByteCount))
            try? handle.close()
        }
        return recording
    }

    /// Removes the journal. Throws when it is still there: the next launch
    /// would offer the walk again, so a hiker's Discard has to hear that it did
    /// not take.
    public func remove() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }
}

/// A recording's journal as the recorder holds it: the file, and the lines
/// waiting to go into it.
///
/// The recorder logs a throw and carries on: a recording stopped for want of
/// its journal would lose the walk the journal is for. A failed write loses
/// nothing. Its lines stay waiting, in order and due, and are tried again with
/// the next line.
///
/// That goes for the header too, and nothing is appended before it lands: a
/// ``begin(_:)`` that failed left the last journal in place, and these lines
/// would replay under its header. A relaunch that takes up the journal it found
/// has no header waiting and appends to it.
public struct WatchRecordingJournalWriter: Sendable {
    private static let logger = Logger(subsystem: "OpenHikesWatch", category: "Recorder")

    public let file: WatchRecordingJournalFile
    private var buffer = WatchRecordingJournalBuffer()
    /// The header of a recording whose journal is not on disk yet.
    private var waitingHeader: WatchRecordingJournalHeader?
    /// What a replay of every line so far, on disk or still waiting, would give
    /// as ``WatchRecoveredRecording/lastRecordedAt``. `nil` before the first.
    private var lastRecordedAt: Date?

    public init(file: WatchRecordingJournalFile) {
        self.file = file
    }

    /// Starts a fresh journal, and forgets anything the last one had waiting.
    public mutating func begin(_ header: WatchRecordingJournalHeader) throws {
        buffer = WatchRecordingJournalBuffer()
        waitingHeader = header
        lastRecordedAt = header.startedAt
        try flush()
    }

    /// Writes lines down, now or with the next batch: see
    /// ``WatchRecordingJournalBuffer``.
    ///
    /// Every line is waiting before anything is written, so that a write that
    /// throws keeps a recovery's pause and resume together.
    public mutating func record(_ entries: WatchRecordingJournalEntry..., at date: Date) throws {
        var isDue = false
        for entry in entries {
            isDue = buffer.add(entry, at: date) || isDue
            if let reachedAt = entry.reachedAt { lastRecordedAt = max(lastRecordedAt ?? reachedAt, reachedAt) }
        }
        if isDue { try flush() }
    }

    /// Writes everything still waiting. The header goes in a write of its own,
    /// so that a retry is one short line and not the whole backlog encoded
    /// again.
    public mutating func flush() throws {
        buffer.makeDue()
        if let header = waitingHeader {
            try file.begin(header)
            waitingHeader = nil
        }
        try file.append(buffer.pending)
        buffer.written()
    }

    /// Hands over a recording that ended by itself, once every line of it is on
    /// disk: with its workout session gone the app can be killed at any moment,
    /// and then the next launch offers what the journal replays.
    ///
    /// A write the disk refuses leaves its lines waiting, and the recording says
    /// so (``WatchRecoveredRecording/isWhollyOnDisk``). It loses nothing while
    /// the app lives, because `accumulator` is the recorder's own.
    public mutating func handOver(
        _ accumulator: WatchWalkAccumulator,
        under header: WatchRecordingJournalHeader,
        wasPaused: Bool,
        wasAutoPaused: Bool
    ) -> WatchRecoveredRecording {
        var isWhollyOnDisk = true
        do {
            try flush()
        } catch {
            isWhollyOnDisk = false
            Self.logger.error("Recording journal not written: \(error.localizedDescription, privacy: .public)")
        }
        return WatchRecoveredRecording(
            header: header,
            accumulator: accumulator,
            wasPaused: wasPaused,
            wasAutoPaused: wasAutoPaused,
            lastRecordedAt: lastRecordedAt ?? header.startedAt,
            isWhollyOnDisk: isWhollyOnDisk
        )
    }

    /// Lets the journal go. Throws when it is still on disk: see
    /// ``WatchRecordingJournalFile/remove()``. What was waiting then stays so,
    /// because the hiker can still carry the recording on.
    public mutating func close() throws {
        try file.remove()
        buffer = WatchRecordingJournalBuffer()
        waitingHeader = nil
    }
}
