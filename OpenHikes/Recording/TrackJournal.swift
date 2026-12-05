//
//  TrackJournal.swift
//  OpenHikes
//
//  Append-only recording storage. The fixed-width tail can be truncated after
//  a crash without losing any complete point before it.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import RealModule

nonisolated enum TrackJournalError: Error, Equatable, Sendable {
    case invalidHeader
    case io(String)
    case unsupportedVersion(UInt16)
}

actor TrackJournal {
    static let headerByteCount = 64
    // The documented fields total 44 bytes: three Doubles, four Floats and
    // one UInt32. Keeping every field is more valuable than pretending this is
    // 40 bytes and silently dropping reported speed.
    static let recordByteCount = 44

    nonisolated let directory: URL
    nonisolated let journalURL: URL
    nonisolated let metadataURL: URL

    private static let magicByte0: UInt8 = 0x4F // O
    private static let magicByte1: UInt8 = 0x54 // T
    private static let magicByte2: UInt8 = 0x52 // R
    private static let magicByte3: UInt8 = 0x4B // K
    private static let magic = Data([magicByte0, magicByte1, magicByte2, magicByte3])
    private static let version: UInt16 = 1
    private static let batchSize = 10
    private static let maximumFlushInterval: TimeInterval = 5
    private static let timestampMatchTolerance: TimeInterval = 0.001
    // Byte offsets within a record (latitude=0, longitude=8, timestamp=16 implicit)
    private static let recordElevationOffset = 24
    private static let recordAccuracyOffset = 28
    private static let recordCourseOffset = 32
    private static let recordSpeedOffset = 36
    private static let recordFlagsOffset = 40

    private let clock: @Sendable () -> Date
    private let openHandle: @Sendable (URL) throws -> any TrackJournalHandle
    private var fileHandle: (any TrackJournalHandle)?
    /// Where the last complete record ends. A write that fails is cut back to
    /// here, because a retry appended after a torn record would put every
    /// fixed-width record behind it at the wrong offset.
    private var committedByteCount: UInt64 = 0
    /// A failed write whose cut-back failed too. Nothing more is written
    /// until the cut succeeds.
    private var hasTornTail = false
    private var pending: [RecordingPoint] = []
    private var metadata: TrackJournalMetadata?
    private var lastFlushAt: Date?

    init(
        directory: URL,
        clock: @escaping @Sendable () -> Date = { Date() },
        openHandle: @escaping @Sendable (URL) throws -> any TrackJournalHandle = { url in
            try FileHandle(forWritingTo: url)
        }
    ) {
        self.directory = directory
        journalURL = directory.appendingPathComponent("recording.otrk")
        metadataURL = directory.appendingPathComponent("recording.json")
        self.clock = clock
        self.openHandle = openHandle
    }

    deinit {
        try? fileHandle?.close()
    }

    /// - Parameter points: what the recording begins with, for one that takes
    ///   over from a hike already under way — see ``RecordingSeed``. Written
    ///   here rather than appended afterwards, so that no journal is ever on
    ///   disk for such a recording without them.
    func start(
        sessionID: UUID,
        startedAt: Date,
        title: String? = nil,
        carrying points: [RecordingPoint] = []
    ) throws {
        assertOffMainThread("Track journal creation must stay off the main thread")
        try closeHandle()
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            for url in [journalURL, metadataURL]
            where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }

            try Self.header(sessionID: sessionID, startedAt: startedAt)
                .write(to: journalURL, options: .atomic)
            let newHandle = try openHandle(journalURL)
            fileHandle = newHandle
            committedByteCount = try newHandle.seekToEnd()
            hasTornTail = false
            let newMetadata = TrackJournalMetadata(
                sessionID: sessionID,
                startedAt: startedAt,
                endedAt: nil,
                lastUpdatedAt: clock(),
                pausedIntervals: [],
                title: title
            )
            metadata = newMetadata
            pending = points
            lastFlushAt = clock()
            try writeMetadata(newMetadata)
            try flush()
        } catch let error as TrackJournalError {
            throw error
        } catch {
            throw TrackJournalError.io(error.localizedDescription)
        }
    }

    func append(_ point: RecordingPoint) throws {
        pending.append(point)
        let now = clock()
        let elapsed = lastFlushAt.map { now.timeIntervalSince($0) } ?? .infinity
        if pending.count >= Self.batchSize || elapsed >= Self.maximumFlushInterval {
            try flush()
        }
    }

    @discardableResult func mergeWidgetFixes(
        _ points: [RecordingPoint],
        duplicateInterval: TimeInterval = 5
    ) throws -> Int {
        assertOffMainThread(
            "Widget fix journal merges must stay off the main thread"
        )
        guard !points.isEmpty else { return 0 }
        try flush()
        guard fileHandle != nil else { throw TrackJournalError.io(String(
            localized: "The recording journal is closed."
        )) }

        let data: Data
        do {
            data = try Data(contentsOf: journalURL)
        } catch {
            throw TrackJournalError.io(error.localizedDescription)
        }
        let timestamps = TimestampIndex(
            Self.decodeRecords(data).map(\.timestamp)
        )
        var accepted: [RecordingPoint] = []
        let tolerance = max(0, duplicateInterval)
        var lastAcceptedTimestamp: Date?
        // A fix taken inside a pause is not part of the track. The widget
        // samples only while a recording is taking fixes, but an auto-pause
        // is backdated to when its stop began, and a fix the widget took
        // since then is one of the stop's.
        let pauses = metadata?.pausedIntervals ?? []
        for var point in points.sorted(by: { $0.timestamp < $1.timestamp }) {
            let duplicatesAccepted = lastAcceptedTimestamp.map { lastTimestamp in
                point.timestamp.timeIntervalSince(lastTimestamp) <= tolerance
            } ?? false
            guard !timestamps.contains(
                point.timestamp,
                within: tolerance
            ), !duplicatesAccepted else { continue }
            guard !pauses.contains(where: { $0.contains(point.timestamp) }) else { continue }
            if Self.opensRunAfterPause(
                at: point.timestamp,
                pauses: pauses,
                recorded: timestamps,
                lastAccepted: lastAcceptedTimestamp
            ) {
                point.flags.insert(.resumed)
            }
            accepted.append(point)
            lastAcceptedTimestamp = point.timestamp
        }
        pending.append(contentsOf: accepted)
        if !accepted.isEmpty {
            try flush()
        }
        return accepted.count
    }

    /// Whether a widget fix taken at `date`, outside every pause, is the
    /// first point of the walk after one, and so the point that opens its
    /// next run.
    ///
    /// The recorder marks its own first fix after a Resume `.resumed`, the
    /// pause boundary the saved route carries. A fix the widget took before
    /// that reaches the journal only at the next merge, and arrived
    /// unmarked, so a fix, a pause and the widget's fix read as a leg walked
    /// across the pause: drawn straight through it, measured, and offered a
    /// name at Stop when it was the recording's only leg (#1973). So the
    /// merge marks it as the recorder would have marked a fix of its own.
    ///
    /// The phone's next fix then walks on from it, unmarked — see
    /// ``RecordingResumeMark``. One the journal already holds, taken after
    /// it but kept before this merge, keeps the mark the recorder gave it,
    /// because the journal is never rewritten: the widget's fix then stands
    /// alone between the two marks, which draws and measures nothing, where
    /// unmarked it drew a line across the pause.
    nonisolated static func opensRunAfterPause(
        at date: Date,
        pauses: [RecordingPauseInterval],
        recorded: TimestampIndex,
        lastAccepted: Date?
    ) -> Bool {
        // The pause just before it: the list is in the order the pauses were
        // made, and the fix is inside none of them.
        guard let resumedAt = pauses.last(where: { $0.endedAt.map { $0 <= date } ?? false })?.endedAt
        else { return false }
        if let lastAccepted, lastAccepted >= resumedAt { return false }
        return !recorded.containsAny(in: resumedAt..<date)
    }

    func pause(at date: Date) throws {
        try flush()
        guard var metadata else { throw TrackJournalError.io(String(localized: "No recording session is open.")) }
        if metadata.pausedIntervals.last?.endedAt != nil || metadata.pausedIntervals.isEmpty {
            metadata.pausedIntervals.append(
                RecordingPauseInterval(startedAt: date, endedAt: nil)
            )
        }
        metadata.lastUpdatedAt = clock()
        self.metadata = metadata
        try writeMetadata(metadata)
    }

    /// Pauses the session from `date`, a moment already behind it, and takes
    /// back every point recorded after `cutoff`.
    ///
    /// An auto-pause is decided minutes into a stop and counted from when the
    /// stop began (``AutoPauseWatch``), so the fixes accepted since are the
    /// stop's own wander and not the walk. Taking them out here leaves the
    /// journal exactly as a pause by hand at that moment would have left it:
    /// a replay after a crash and the preparation at Stop then reach the
    /// boundaries the live recording showed, with no record of a new kind
    /// and no new version of this file.
    ///
    /// The points go first and the pause is written second. A process that
    /// ends between the two leaves a recording that was never paused and is
    /// short the stop's wander, which a relaunch recovers as it would any
    /// other.
    func pause(at date: Date, discardingPointsAfter cutoff: Date) throws {
        try flush()
        try discardRecords(after: cutoff)
        try pause(at: date)
    }

    func resume(at date: Date) throws {
        try flush()
        guard var metadata else { throw TrackJournalError.io(String(localized: "No recording session is open.")) }
        if let index = metadata.pausedIntervals.indices.last,
           metadata.pausedIntervals[index].endedAt == nil {
            metadata.pausedIntervals[index].endedAt = date
        }
        metadata.endedAt = nil
        metadata.lastUpdatedAt = clock()
        self.metadata = metadata
        try writeMetadata(metadata)
    }

    func finish(at date: Date) throws {
        try flush()
        guard var metadata else { throw TrackJournalError.io(String(localized: "No recording session is open.")) }
        if let index = metadata.pausedIntervals.indices.last,
           metadata.pausedIntervals[index].endedAt == nil {
            metadata.pausedIntervals[index].endedAt = date
        }
        metadata.endedAt = date
        metadata.lastUpdatedAt = clock()
        self.metadata = metadata
        try writeMetadata(metadata)
        try closeHandle()
    }

    func flush() throws {
        assertOffMainThread("Track journal writes must stay off the main thread")
        guard !pending.isEmpty else { return }
        guard let fileHandle else { throw TrackJournalError.io(String(localized: "The recording journal is closed.")) }

        do {
            var bytes = Data()
            bytes.reserveCapacity(pending.count * Self.recordByteCount)
            for point in pending {
                bytes.append(Self.encode(point))
            }
            try appendRecords(bytes, to: fileHandle)
            pending.removeAll(keepingCapacity: true)
            lastFlushAt = clock()
            if var updatedMetadata = metadata {
                updatedMetadata.lastUpdatedAt = lastFlushAt ?? clock()
                metadata = updatedMetadata
                try writeMetadata(updatedMetadata)
            }
        } catch let error as TrackJournalError {
            throw error
        } catch {
            throw TrackJournalError.io(error.localizedDescription)
        }
    }

    func loadSession() throws -> TrackJournalSession? {
        assertOffMainThread("Track journal recovery must stay off the main thread")
        if fileHandle != nil {
            try flush()
        }
        guard FileManager.default.fileExists(atPath: journalURL.path),
              FileManager.default.fileExists(atPath: metadataURL.path)
        else { return nil }

        do {
            let loadedMetadata = try matchedMetadata()
            let data = try Data(contentsOf: journalURL)
            return TrackJournalSession(
                metadata: loadedMetadata,
                points: Self.decodeRecords(data)
            )
        } catch let error as TrackJournalError {
            throw error
        } catch {
            throw TrackJournalError.io(error.localizedDescription)
        }
    }

    func reopenForAppending() throws {
        assertOffMainThread("Track journal recovery must stay off the main thread")
        guard fileHandle == nil else { return }
        do {
            let reopenedMetadata = try matchedMetadata()

            let newHandle = try openHandle(journalURL)
            fileHandle = newHandle
            let size = try newHandle.seekToEnd()
            let completeSize = UInt64(
                Self.headerByteCount
                    + Self.pointCount(fileSize: Int64(size))
                        * Self.recordByteCount
            )
            if size != completeSize {
                try newHandle.truncate(atOffset: completeSize)
            }
            committedByteCount = try newHandle.seekToEnd()
            hasTornTail = false
            metadata = reopenedMetadata
            lastFlushAt = clock()
        } catch let error as TrackJournalError {
            try? fileHandle?.close()
            fileHandle = nil
            throw error
        } catch {
            try? fileHandle?.close()
            fileHandle = nil
            throw TrackJournalError.io(error.localizedDescription)
        }
    }

    func discard() throws {
        assertOffMainThread("Track journal deletion must stay off the main thread")
        try closeHandle()
        do {
            if FileManager.default.fileExists(atPath: journalURL.path) {
                try FileManager.default.removeItem(at: journalURL)
            }
            if FileManager.default.fileExists(atPath: metadataURL.path) {
                try FileManager.default.removeItem(at: metadataURL)
            }
            pending = []
            metadata = nil
            lastFlushAt = nil
        } catch {
            throw TrackJournalError.io(error.localizedDescription)
        }
    }

    /// Discards the journal only while it still holds `sessionID`.
    ///
    /// For a Start abandoned while its ``start(sessionID:startedAt:title:)``
    /// was in flight: by the time it can clean up, the Discard that abandoned
    /// it may already have removed these files, and a newer Start may have
    /// written its own. Only the abandoned session's files are its to remove.
    func discard(ifSessionIs sessionID: UUID) throws {
        guard metadata?.sessionID == sessionID else { return }
        try discard()
    }

    /// Closes the active handle without changing session metadata. Production
    /// process termination does this implicitly; recovery tests use it to
    /// model a fresh launch against the same open journal.
    func close() throws {
        try flush()
        try closeHandle()
    }
}

extension TrackJournal {
    nonisolated static func pointCount(fileSize: Int64) -> Int {
        guard fileSize >= Int64(headerByteCount) else { return 0 }
        return Int((fileSize - Int64(headerByteCount)) / Int64(recordByteCount))
    }
}

// MARK: - Private instance helpers

private extension TrackJournal {
    func closeHandle() throws {
        do {
            try fileHandle?.close()
            fileHandle = nil
        } catch {
            throw TrackJournalError.io(error.localizedDescription)
        }
    }

    /// Writes whole records after the last complete one. A write that fails
    /// is cut back to where the file ended, and a cut that fails too is made
    /// by the next call before it writes anything.
    ///
    /// The points stay pending until this returns, so a retry writes them
    /// again — and it must write them at `committedByteCount`, not after
    /// whatever part of the failed attempt reached the disk. A `synchronize()`
    /// that fails is cut back too: the bytes may be in the file, and leaving
    /// them would write the same fixes twice.
    func appendRecords(_ bytes: Data, to handle: any TrackJournalHandle) throws {
        if hasTornTail {
            try handle.truncate(atOffset: committedByteCount)
            hasTornTail = false
        }
        do {
            try handle.write(contentsOf: bytes)
            try handle.synchronize()
        } catch {
            do {
                try handle.truncate(atOffset: committedByteCount)
            } catch {
                hasTornTail = true
            }
            throw error
        }
        committedByteCount += UInt64(bytes.count)
    }

    /// Cuts the file back to its last record at or before `cutoff`.
    ///
    /// The records to go are the file's tail, because points are appended as
    /// they are accepted. A widget fix merged late is the one record that can
    /// sit behind a newer one, so any record after the cut that is itself not
    /// after `cutoff` is written back.
    func discardRecords(after cutoff: Date) throws {
        guard let fileHandle else { throw TrackJournalError.io(String(localized: "The recording journal is closed.")) }
        do {
            let data = try Data(contentsOf: journalURL)
            let points = Self.decodeRecords(data)
            guard let firstDiscarded = points.firstIndex(where: { $0.timestamp > cutoff }) else { return }
            var kept = Data()
            for index in points.indices[firstDiscarded...] where points[index].timestamp <= cutoff {
                let offset = Self.headerByteCount + index * Self.recordByteCount
                kept.append(data[offset..<(offset + Self.recordByteCount)])
            }
            let cut = UInt64(Self.headerByteCount + firstDiscarded * Self.recordByteCount)
            try fileHandle.truncate(atOffset: cut)
            committedByteCount = cut
            hasTornTail = false
            if kept.isEmpty {
                try fileHandle.synchronize()
            } else {
                try appendRecords(kept, to: fileHandle)
            }
        } catch let error as TrackJournalError {
            throw error
        } catch {
            throw TrackJournalError.io(error.localizedDescription)
        }
    }

    /// The session's metadata, once the journal's header is found to name the
    /// same session and start time.
    ///
    /// Only the header is read here, through a handle, never the records:
    /// this runs on every Resume, and twice during recovery around a
    /// ``loadSession()`` that reads the whole file anyway.
    func matchedMetadata() throws -> TrackJournalMetadata {
        let metadata = try JSONDecoder().decode(
            TrackJournalMetadata.self,
            from: Data(contentsOf: metadataURL)
        )
        let reader = try FileHandle(forReadingFrom: journalURL)
        defer { try? reader.close() }
        let header = try Self.decodeHeader(reader.read(upToCount: Self.headerByteCount) ?? Data())
        guard header.sessionID == metadata.sessionID,
              header.startedAt.timeIntervalSince1970.isApproximatelyEqual(
                to: metadata.startedAt.timeIntervalSince1970,
                absoluteTolerance: Self.timestampMatchTolerance
              )
        else { throw TrackJournalError.invalidHeader }
        return metadata
    }

    func writeMetadata(_ metadata: TrackJournalMetadata) throws {
        do {
            let data = try JSONEncoder().encode(metadata)
            try data.write(to: metadataURL, options: .atomic)
        } catch {
            throw TrackJournalError.io(error.localizedDescription)
        }
    }
}

// MARK: - Private static helpers

private extension TrackJournal {
    nonisolated static func header(
        sessionID: UUID,
        startedAt: Date
    ) -> Data {
        var data = Data()
        data.reserveCapacity(headerByteCount)
        data.append(magic)
        data.appendLittleEndian(version)
        data.appendLittleEndian(UInt16(0))

        var uuid = sessionID.uuid
        withUnsafeBytes(of: &uuid) { data.append(contentsOf: $0) }
        data.appendLittleEndian(startedAt.timeIntervalSince1970.bitPattern)
        data.append(Data(repeating: 0, count: headerByteCount - data.count))
        return data
    }

    nonisolated static func decodeHeader(
        _ data: Data
    ) throws(TrackJournalError) -> (sessionID: UUID, startedAt: Date) {
        guard data.count >= headerByteCount,
              data.prefix(magic.count) == magic else { throw .invalidHeader }

        let version: UInt16 = data.littleEndianValue(at: 4)
        guard version == self.version else { throw .unsupportedVersion(version) }
        let uuidBytes = Array(data[8..<24])
        let sessionID = UUID(uuid: (
            uuidBytes[0], uuidBytes[1], uuidBytes[2], uuidBytes[3],
            uuidBytes[4], uuidBytes[5], uuidBytes[6], uuidBytes[7],
            uuidBytes[8], uuidBytes[9], uuidBytes[10], uuidBytes[11],
            uuidBytes[12], uuidBytes[13], uuidBytes[14], uuidBytes[15]
        ))
        let startedBits: UInt64 = data.littleEndianValue(at: 24)
        return (
            sessionID,
            Date(timeIntervalSince1970: Double(bitPattern: startedBits))
        )
    }

    nonisolated static func encode(_ point: RecordingPoint) -> Data {
        var data = Data()
        data.reserveCapacity(recordByteCount)
        data.appendLittleEndian(point.latitude.bitPattern)
        data.appendLittleEndian(point.longitude.bitPattern)
        data.appendLittleEndian(point.timestamp.timeIntervalSince1970.bitPattern)
        data.appendLittleEndian(Float(point.elevation ?? .nan).bitPattern)
        data.appendLittleEndian(Float(point.horizontalAccuracy).bitPattern)
        data.appendLittleEndian(Float(point.course ?? .nan).bitPattern)
        data.appendLittleEndian(Float(point.speed ?? .nan).bitPattern)
        data.appendLittleEndian(point.flags.rawValue)
        return data
    }

    nonisolated static func decodeRecords(_ data: Data) -> [RecordingPoint] {
        let count = pointCount(fileSize: Int64(data.count))
        var points: [RecordingPoint] = []
        points.reserveCapacity(count)

        for index in 0..<count {
            let offset = headerByteCount + index * recordByteCount
            let latitude = Double(
                bitPattern: data.littleEndianValue(at: offset)
            )
            let longitude = Double(
                bitPattern: data.littleEndianValue(at: offset + 8)
            )
            let timestamp = Double(
                bitPattern: data.littleEndianValue(at: offset + 16)
            )
            let elevation = Float(
                bitPattern: data.littleEndianValue(at: offset + recordElevationOffset)
            )
            let accuracy = Float(
                bitPattern: data.littleEndianValue(at: offset + recordAccuracyOffset)
            )
            let course = Float(
                bitPattern: data.littleEndianValue(at: offset + recordCourseOffset)
            )
            let speed = Float(
                bitPattern: data.littleEndianValue(at: offset + recordSpeedOffset)
            )
            let flags: UInt32 = data.littleEndianValue(at: offset + recordFlagsOffset)

            points.append(
                RecordingPoint(
                    latitude: latitude,
                    longitude: longitude,
                    timestamp: Date(timeIntervalSince1970: timestamp),
                    horizontalAccuracy: Double(accuracy),
                    // `isFinite`, not `!isNaN`: NaN is what this file writes
                    // for *absent*, and an infinity is what a glitched
                    // barometer, a hand-edited journal or a mirrored
                    // pre-guard recording can leave here. Both mean the same
                    // thing to everything downstream — `Hike+Statistics` and
                    // `GPXImport` already drop a non-finite height — and an
                    // infinity that gets past this point reaches `Hike.route`,
                    // where it poisons the elevation chart's buckets and the
                    // exported `<ele>`.
                    elevation: elevation.isFinite ? Double(elevation) : nil,
                    course: course.isFinite ? Double(course) : nil,
                    speed: speed.isFinite ? Double(speed) : nil,
                    flags: RecordingPointFlags(rawValue: flags)
                )
            )
        }
        return points
    }
}

nonisolated private extension Data {
    mutating func appendLittleEndian<Value: FixedWidthInteger>(_ value: Value) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }

    func littleEndianValue<Value: FixedWidthInteger>(at offset: Int) -> Value {
        let value: Value = withUnsafeBytes { bytes in
            bytes.loadUnaligned(fromByteOffset: offset, as: Value.self)
        }
        return Value(littleEndian: value)
    }
}
