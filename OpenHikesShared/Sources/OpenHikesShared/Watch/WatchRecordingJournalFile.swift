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
    /// stops at the first line that does not decode. The disk can refuse that
    /// cut, or ``recover()``'s, so nothing is written behind a torn line until
    /// it is gone.
    public func append(_ entries: [WatchRecordingJournalEntry]) throws {
        guard !entries.isEmpty else { return }
        // Opened before anything is encoded: with no file the writer retries at
        // every line, and would encode a growing backlog only to be refused.
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        var data = Data()
        for entry in entries { data.append(try entry.line()) }
        try cutTornTail(of: handle)
        let end = try handle.seekToEnd()
        do {
            try handle.write(contentsOf: data)
        } catch {
            try? handle.truncate(atOffset: end)
            throw error
        }
    }

    /// Cuts the journal back to its last whole line, if it does not end in one.
    private func cutTornTail(of handle: FileHandle) throws {
        let end = try handle.seekToEnd()
        guard end > 0 else { return }
        try handle.seek(toOffset: end - 1)
        guard try handle.read(upToCount: 1)?.first != WatchRecordingJournalEntry.newline else { return }
        guard let replayed = WatchRecoveredRecording.replaying(try Data(contentsOf: url)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try handle.truncate(atOffset: UInt64(replayed.validByteCount))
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

    /// Whether a recording in the journal is one this process found there,
    /// carried on since or not. The last Stop may have queued it and lost only
    /// the journal's removal, and the phone may have it by now.
    public private(set) var holdsFoundRecording = true

    public init(file: WatchRecordingJournalFile) {
        self.file = file
    }

    /// Starts a fresh journal, and forgets anything the last one had waiting.
    public mutating func begin(_ header: WatchRecordingJournalHeader) throws {
        buffer = WatchRecordingJournalBuffer()
        waitingHeader = header
        holdsFoundRecording = false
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

    /// Writes down that a recording is carried on, under a session of its own
    /// and with the time nothing observed as a pause.
    ///
    /// The phone keeps the first walk that arrives under a session, and may
    /// have this one's already: a copy the last Stop queued goes across
    /// whenever it can. Under the old session everything recorded from here on
    /// would be dropped as a repeat. With the new one the phone at worst gets
    /// the first part twice.
    ///
    /// The pause is dated to when the recording stopped and not to `now`, so
    /// that one that ends again before its next fix still ends there.
    ///
    /// - Returns: the new session, which the recorder goes on under even if the
    ///   disk refused these lines. They stay ahead of every later one, so
    ///   nothing recorded from here on can land under the old session.
    public mutating func carryOn(
        _ recovered: WatchRecoveredRecording,
        paused: Bool,
        autoPaused: Bool,
        at now: Date
    ) -> UUID {
        let sessionID = UUID()
        let stoppedAt = recovered.lastRecordedAt
        do {
            // As the app's, so that a second relaunch takes it up too. It takes
            // nothing back: no kept fix is later than `stoppedAt`.
            if autoPaused {
                try record(.continued(as: sessionID), .autoPaused(stoppedAt), at: now)
            } else if paused {
                try record(.continued(as: sessionID), .paused(stoppedAt), at: now)
            } else {
                try record(.continued(as: sessionID), .paused(stoppedAt), .resumed(now), at: now)
            }
        } catch {
            Self.logger.error("Recording journal not written: \(error.localizedDescription, privacy: .public)")
        }
        return sessionID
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
