//
//  WatchRecordingJournal.swift
//  OpenHikesShared
//
//  What a watch recording writes down while it is happening, so that a process
//  that dies mid-walk leaves the walk behind. Until Stop there is no other
//  copy. It is the watch's own and never crosses: see ``WatchRecordedWalk``.
//
//  It holds events, not totals: a line for each fix, pause and resume, replayed
//  through a fresh ``WatchWalkAccumulator``. So the totals cannot disagree with
//  the track, and a line is only ever appended, where rewriting a six-hour
//  track every half minute would write hundreds of megabytes.
//
//  A torn tail is expected: a process killed mid-append leaves half a line.
//  Recovery keeps every whole line before the first that does not decode, and
//  nothing after it.
//

import Foundation
import OSLog

public struct WatchRecordingJournalHeader: Codable, Sendable, Equatable {
    public var sessionID: UUID
    public var startedAt: Date
    public var trailHikeID: UUID?
    public var title: String?

    public init(sessionID: UUID, startedAt: Date, trailHikeID: UUID? = nil, title: String? = nil) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.trailHikeID = trailHikeID
        self.title = title
    }
}

/// One line of a recording's journal.
public enum WatchRecordingJournalEntry: Codable, Sendable, Equatable {
    /// A pause Auto-Pause made at a stop, dated to when the stop began, which
    /// is behind the lines before it: see
    /// ``WatchWalkAccumulator/pause(since:)``. A line of its own and not a cut
    /// of the file's tail, because the journal is only ever appended to.
    case autoPaused(Date)
    /// Always the first line, and only ever the first.
    case began(WatchRecordingJournalHeader)
    /// The recording goes on under another session, and so does all of it
    /// before this line: see
    /// ``WatchRecordingJournalWriter/carryOn(_:paused:autoPaused:at:)``.
    /// 1.8.1 and earlier read a journal only as far as this.
    case continued(as: UUID)
    /// A fix the accumulator kept.
    case fix(WatchRecordedFix)
    case paused(Date)
    case resumed(Date)

    /// The moment this line shows the recording to have reached, or `nil` for
    /// one after which nothing is recorded until the next fix.
    var reachedAt: Date? {
        switch self {
        case .began(let header): header.startedAt
        case .fix(let fix): fix.timestamp
        case .autoPaused(let date), .paused(let date): date
        case .continued, .resumed: nil
        }
    }

    /// One JSON object and a newline.
    public func line() throws -> Data {
        var data = try JSONEncoder().encode(self)
        data.append(Self.newline)
        return data
    }

    static let newline = UInt8(ascii: "\n")
}

/// A recording rebuilt from its journal, or handed over by the recorder as its
/// journal would replay it.
public struct WatchRecoveredRecording: Sendable, Equatable {
    public var header: WatchRecordingJournalHeader
    /// As of its last line.
    public var accumulator: WatchWalkAccumulator
    public var wasPaused: Bool
    /// Whether that pause was one Auto-Pause made, which a relaunch under the
    /// recovered workout session takes up again.
    public var wasAutoPaused = false
    /// The last moment the journal can vouch for: its latest fix or pause, or
    /// else the start.
    public var lastRecordedAt: Date
    /// Whether the journal holds all of it. `false` only for a recording handed
    /// over in memory after the disk refused a write: what is missing goes with
    /// the app unless the hiker saves it.
    public var isWhollyOnDisk = true

    public var sessionID: UUID { header.sessionID }

    /// Rebuilds a recording from a journal's bytes, or `nil` when they have no
    /// header.
    ///
    /// Each line is applied in place: a copy taken per line would copy every
    /// fix so far on every fix, before the watch's first frame.
    ///
    /// - Returns: the recording, and how many leading bytes are whole lines, so
    ///   that the caller can cut a torn tail off. A line appended to half a
    ///   line would not decode, and would take every later one with it.
    public static func replaying(_ data: Data) -> (recording: Self, validByteCount: Int)? {
        var lines = JournalLines(data)
        guard case .began(let header)? = lines.next() else { return nil }
        var recording = Self(
            header: header,
            accumulator: WatchWalkAccumulator(),
            wasPaused: false,
            lastRecordedAt: header.startedAt
        )
        var validByteCount = lines.consumedByteCount
        while let entry = lines.next(), recording.apply(entry) {
            validByteCount = lines.consumedByteCount
        }
        return (recording, validByteCount)
    }

    /// Applies one more line, or answers `false` and changes nothing for a
    /// second header.
    private mutating func apply(_ entry: WatchRecordingJournalEntry) -> Bool {
        switch entry {
        case .began:
            return false
        case .continued(let sessionID):
            header.sessionID = sessionID
        case .fix(let fix):
            if fix.resumesAfterPause { accumulator.pause() }
            accumulator.accept(
                latitude: fix.latitude,
                longitude: fix.longitude,
                timestamp: fix.timestamp,
                horizontalAccuracy: fix.horizontalAccuracy,
                elevationMeters: fix.elevationMeters
            )
        case .paused:
            accumulator.pause()
            wasPaused = true
            wasAutoPaused = false
        case .autoPaused(let date):
            accumulator.pause(since: date)
            wasPaused = true
            wasAutoPaused = true
        case .resumed:
            wasPaused = false
            wasAutoPaused = false
        }
        if let reachedAt = entry.reachedAt { lastRecordedAt = max(lastRecordedAt, reachedAt) }
        return true
    }

    /// Whether `walk`, the queue's copy of this session, holds every fix of
    /// this recording. It can hold more: Stop writes it from the accumulator,
    /// and lets the journal go with lines still waiting.
    ///
    /// A session's fixes are in time order, so comparing the one in the place
    /// of this recording's last is enough.
    public func isHeld(by walk: WatchRecordedWalk) -> Bool {
        let held = accumulator.fixes
        guard walk.sessionID == sessionID, walk.fixes.count >= held.count else { return false }
        guard let last = held.last else { return true }
        return walk.fixes[held.count - 1].timestamp == last.timestamp
    }

    /// The walk this recording had become when it was interrupted, or `nil` if
    /// it is not worth keeping. It ends at ``lastRecordedAt``, not now, or it
    /// would claim the hours before the relaunch.
    public func finishedWalk() -> WatchRecordedWalk? {
        accumulator.recordedWalk(
            sessionID: header.sessionID,
            startedAt: header.startedAt,
            endedAt: lastRecordedAt,
            title: header.title
        )
    }
}

/// A journal's whole lines, in order, up to the first that does not decode or
/// that no newline ends.
private struct JournalLines: IteratorProtocol {
    private let data: Data
    private var lineStart: Data.Index
    private let decoder = JSONDecoder()
    private(set) var consumedByteCount = 0

    init(_ data: Data) {
        self.data = data
        lineStart = data.startIndex
    }

    mutating func next() -> WatchRecordingJournalEntry? {
        guard let newline = data[lineStart...].firstIndex(of: WatchRecordingJournalEntry.newline),
              let entry = try? decoder.decode(WatchRecordingJournalEntry.self, from: data[lineStart..<newline])
        else { return nil }
        lineStart = data.index(after: newline)
        consumedByteCount = data.distance(from: data.startIndex, to: lineStart)
        return entry
    }
}

/// What to do with a journal found at launch.
public enum WatchRecordingRecovery: Sendable, Equatable {
    /// The walk reached the outbound queue and only the journal's removal was
    /// lost.
    case alreadyQueued
    /// No journal, or one with no recording in it.
    case nothing
    case offer(WatchRecoveredRecording)
    /// A journal that is there and could not be read just now. Not ``nothing``,
    /// because Start would write over what may be the only copy of a walk. The
    /// next time it is asked may do better, and the hiker can throw it away.
    case unreadable

    private static let logger = Logger(subsystem: "OpenHikesWatch", category: "Recorder")

    /// Reads and replays `journal`, cutting a torn tail off, and asks `queue`
    /// whether it has the walk already. Off the main actor, since a six-hour
    /// journal is tens of thousands of lines, so the recorder holds Start back
    /// until this answers.
    ///
    /// Stop queues the walk before it removes the journal, so a process killed
    /// between the two leaves both, and then the queue's copy counts. But only
    /// if it reads back and holds every fix the journal does: offering a walk
    /// twice costs the hiker a question, and the other mistake costs the walk.
    ///
    /// A walk the phone has confirmed by then is offered too. Nothing is lost
    /// by it: Save Hike sends the same session, which the phone knows, and
    /// Continue records under another.
    @concurrent
    public static func checking(_ journal: WatchRecordingJournalFile, against queue: WatchWalkQueue) async -> Self {
        var recording: WatchRecoveredRecording
        do {
            guard let recovered = try journal.recover() else { return .nothing }
            recording = recovered
        } catch {
            logger.error("The recording journal could not be read: \(error.localizedDescription, privacy: .public)")
            return .unreadable
        }
        guard let queued = await queue.walk(recording.sessionID) else { return .offer(recording) }
        if recording.isHeld(by: queued) { return .alreadyQueued }
        // 1.8.1 and earlier carried a recording on under the session whose copy
        // was queued. That copy can reach the phone before the hiker answers,
        // and the phone would drop the whole walk as a repeat of it. Written
        // down, because its receipt takes the copy off the queue, and the next
        // launch would find nothing to compare the journal with.
        recording.header.sessionID = UUID()
        do {
            try journal.append([.continued(as: recording.sessionID)])
        } catch {
            logger.error("Recording journal not written: \(error.localizedDescription, privacy: .public)")
        }
        return .offer(recording)
    }
}

/// Journal lines waiting to be written, and when they are due.
///
/// Fixes wait, because losing the last half minute to a crash costs only a
/// sliver of the line. A header, a pause or a resume is written at once with
/// whatever is waiting, because each changes what a recovery does.
struct WatchRecordingJournalBuffer: Sendable, Equatable {
    static let maximumPendingFixes = 12
    /// Measured on the fixes' own clock.
    static let maximumPendingSeconds: TimeInterval = 30

    private(set) var pending: [WatchRecordingJournalEntry] = []
    private var oldestPendingAt: Date?
    private var isDue = false

    init() { /* nothing waiting */ }

    /// Adds a line. Returns whether ``pending`` is due to be written now. Once
    /// due it stays so until ``written()``, so that a pause a write threw on
    /// goes with the next fix.
    mutating func add(_ entry: WatchRecordingJournalEntry, at date: Date) -> Bool {
        pending.append(entry)
        if case .fix = entry {
            let oldest = oldestPendingAt ?? date
            oldestPendingAt = oldest
            isDue = isDue || pending.count >= Self.maximumPendingFixes
                || date.timeIntervalSince(oldest) >= Self.maximumPendingSeconds
        } else {
            isDue = true
        }
        return isDue
    }

    /// Makes ``pending`` due until ``written()``, whatever it holds.
    mutating func makeDue() {
        isDue = true
    }

    /// Forgets everything waiting. Called only once it is on disk.
    mutating func written() {
        pending = []
        oldestPendingAt = nil
        isDue = false
    }
}
