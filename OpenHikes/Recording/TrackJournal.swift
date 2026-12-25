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
import os
import RealModule

nonisolated enum TrackJournalError: LogOnlyError, Equatable, Sendable {
    case invalidHeader
    case io(String)
    case unsupportedVersion(UInt16)
}

/// Why the journal is short of what it was given: the one cause a hiker can
/// put right, and every other.
nonisolated enum TrackJournalWriteFailure: Equatable, Sendable {
    case other
    case storageFull

    init(_ error: any Error) {
        self = (error as? CocoaError)?.code == .fileWriteOutOfSpace ? .storageFull : .other
    }
}

/// Whatever is to be written is noted in memory first and then written by
/// ``flush()``. So a write that fails loses nothing: it stays owed, in its
/// place, and the next write makes it.
actor TrackJournal {
    static let headerByteCount = 64
    // Three Doubles, four Floats and one UInt32.
    static let recordByteCount = 44

    nonisolated let directory: URL
    nonisolated let journalURL: URL
    nonisolated let metadataURL: URL

    private static let magic = Data("OTRK".utf8)
    private static let version: UInt16 = 1
    private static let batchSize = 10
    /// The most points one write takes. With the disk full, each fix tries one
    /// such write again, however long the walk has grown behind it.
    private static let maximumWriteSize = 256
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
    /// Where the last record that counts ends. A write that fails is cut back
    /// to here, because a retry appended after a torn record would put every
    /// fixed-width record behind it at the wrong offset.
    private var committedByteCount: UInt64 = 0
    /// Whether the file runs on past ``committedByteCount``: after a failed
    /// write whose cut-back failed too, with a record an earlier launch left
    /// torn, or with those a backdated pause took back. Nothing more is written
    /// until the cut succeeds.
    private var hasTailToCut = false
    /// The moment a backdated pause began, until the file has been read for
    /// the records to take back.
    private var owedCutoff: Date?
    /// The points the file does not have yet, in the order they belong in it.
    /// All that a disk that stays full can make grow, by 80 bytes a fix: 3.5 MB
    /// for twelve hours of a fix every second.
    private var pending: [RecordingPoint] = []
    private var metadata: TrackJournalMetadata?
    private var isMetadataOwed = false
    private var lastFlushAt: Date?
    /// Why the last write failed, until one has written everything.
    private(set) var writeFailure: TrackJournalWriteFailure?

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
    ///   over from a hike already under way (``RecordingSeed``). In the same
    ///   write as the header, so that no journal of such a recording is ever on
    ///   disk without them.
    ///
    /// The metadata is written first: a journal without any comes back as a
    /// recording, and a Start that ends between the two never began.
    func start(
        sessionID: UUID,
        startedAt: Date,
        carrying points: [RecordingPoint] = []
    ) throws {
        assertOffMainThread("Track journal creation must stay off the main thread")
        try closeHandle()
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try removeFiles()

            metadata = TrackJournalMetadata(
                sessionID: sessionID,
                startedAt: startedAt,
                lastUpdatedAt: clock(),
                pausedIntervals: []
            )
            isMetadataOwed = true
            try writeMetadata()

            var file = Self.header(sessionID: sessionID, startedAt: startedAt)
            for point in points { file.append(Self.encode(point)) }
            try file.write(to: journalURL, options: .atomic)
            let newHandle = try openHandle(journalURL)
            fileHandle = newHandle
            try newHandle.synchronize()
            committedByteCount = try newHandle.seekToEnd()
            hasTailToCut = false
            owedCutoff = nil
            pending = []
            lastFlushAt = clock()
            writeFailure = nil
        } catch {
            // Left on disk, the Start that failed would come back as a
            // recording at the next launch.
            try? discard()
            throw error as? TrackJournalError ?? .io(error.publicLogText)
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

    /// Adds the widget's fixes the journal has none for to the points to be
    /// written, and answers how many there were. The widget keeps its own copy
    /// until a ``flush()`` after this has succeeded.
    ///
    /// A Stop that could not read the walk back has closed the journal, and
    /// the next one still has the widget's fixes to merge.
    @discardableResult func mergeWidgetFixes(_ points: [RecordingPoint]) throws -> Int {
        assertOffMainThread(
            "Widget fix journal merges must stay off the main thread"
        )
        guard !points.isEmpty else { return 0 }
        try reopenForAppending()

        let timestamps: TimestampIndex
        do {
            timestamps = TimestampIndex(try openRecords().map(\.timestamp))
        } catch {
            throw TrackJournalError.io(error.publicLogText)
        }
        var accepted: [RecordingPoint] = []
        // Normalization's own window: a fix kept here and dropped there would
        // take the mark of a run it opens with it.
        let tolerance = RecordingPreparation.widgetDuplicateSeconds
        var lastAcceptedTimestamp: Date?
        // A fix taken inside a pause is not part of the track. The widget can
        // have taken one there, because an auto-pause is backdated to when its
        // stop began.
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
        return accepted.count
    }

    /// Whether a widget fix taken at `date`, outside every pause, is the first
    /// point of the walk after one, and so the point that opens its next run.
    ///
    /// The merge marks such a fix `.resumed`, as the recorder marks its own
    /// first fix after a Resume. Unmarked, the pause would read as a leg
    /// walked across it.
    ///
    /// The phone's next fix then walks on from it, unmarked: see
    /// ``RecordingResumeMark``. One the journal already holds keeps its mark,
    /// because the journal is never rewritten: the widget's fix then stands
    /// alone between two marks, and draws and measures nothing.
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
        try changeMetadata { metadata in
            if metadata.pausedIntervals.last?.endedAt != nil || metadata.pausedIntervals.isEmpty {
                metadata.pausedIntervals.append(
                    RecordingPauseInterval(startedAt: date, endedAt: nil)
                )
            }
        }
        try flush()
    }

    /// Pauses the session from `date`, a moment already behind it, and takes
    /// back every point recorded after it.
    ///
    /// An auto-pause is decided minutes into a stop (``AutoPauseWatch``), and
    /// the fixes since are the stop's own wander. Taken out here, they leave
    /// the journal as a pause by hand at that moment would have, so a replay
    /// and the preparation at Stop reach the boundaries the live recording
    /// showed.
    ///
    /// The points go first and the pause is written second. A process that
    /// ends between the two leaves a recording that was never paused and is
    /// short the stop's wander, which a relaunch recovers as any other.
    func pause(backdatedTo date: Date) throws {
        pending.removeAll { $0.timestamp > date }
        owedCutoff = owedCutoff.map { min($0, date) } ?? date
        try pause(at: date)
    }

    func resume(at date: Date) throws {
        try changeMetadata { metadata in
            metadata.closeOpenPause(at: date)
            metadata.endedAt = nil
        }
        try flush()
    }

    /// The names are for a launch that has to save the walk from this journal,
    /// and cannot ask for them again: see ``HikeRecorder/stop(customName:offeredTitle:)``.
    func finish(at date: Date, customName: String? = nil, offeredTitle: String? = nil) throws {
        try flush()
        try changeMetadata { metadata in
            metadata.closeOpenPause(at: date)
            metadata.endedAt = date
            metadata.customName = customName
            metadata.offeredTitle = offeredTitle
        }
        try flush()
        try closeHandle()
    }

    /// Writes the title a finished walk is listed under, for a later launch to
    /// save it by. One made up here can name a town that launch has yet to ask
    /// for.
    func keepTitle(_ title: String) throws {
        try changeMetadata { $0.offeredTitle = title }
        try flush()
    }

    /// Writes everything the files are short of: the points first, and then
    /// the metadata, so that no pause or end is on disk before the walk it is
    /// about.
    func flush() throws {
        assertOffMainThread("Track journal writes must stay off the main thread")
        do {
            try takeBackOwedRecords()
            try writePending()
            try writeMetadata()
            writeFailure = nil
        } catch {
            writeFailure = TrackJournalWriteFailure(error)
            throw error as? TrackJournalError ?? .io(error.publicLogText)
        }
    }

    /// The recording as it stands: for an open journal with the points and the
    /// changes still waiting to be written, and for any other as it is on disk.
    func loadSession() throws -> TrackJournalSession? {
        assertOffMainThread("Track journal recovery must stay off the main thread")
        do {
            if fileHandle != nil, let metadata {
                return TrackJournalSession(metadata: metadata, points: try openRecords())
            }
            guard try Self.isPresent(journalURL) else { return nil }
            let loadedMetadata = try matchedMetadata()
            let data = try Data(contentsOf: journalURL)
            return TrackJournalSession(
                metadata: loadedMetadata,
                points: Self.decodeRecords(data)
            )
        } catch let error as TrackJournalError {
            throw error
        } catch {
            throw TrackJournalError.io(error.publicLogText)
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
            committedByteCount = completeSize
            hasTailToCut = size != completeSize
            metadata = reopenedMetadata
            lastFlushAt = clock()
        } catch let error as TrackJournalError {
            try? fileHandle?.close()
            fileHandle = nil
            throw error
        } catch {
            try? fileHandle?.close()
            fileHandle = nil
            throw TrackJournalError.io(error.publicLogText)
        }
    }

    func discard() throws {
        assertOffMainThread("Track journal deletion must stay off the main thread")
        try closeHandle()
        do {
            try removeFiles()
            pending = []
            owedCutoff = nil
            metadata = nil
            isMetadataOwed = false
            lastFlushAt = nil
            writeFailure = nil
        } catch {
            throw TrackJournalError.io(error.publicLogText)
        }
    }

    /// Discards the journal only while it still holds `sessionID`: for a Start
    /// abandoned while its ``start(sessionID:startedAt:carrying:)`` was in
    /// flight, because a newer Start may have written its own files by the
    /// time it cleans up.
    func discard(ifSessionIs sessionID: UUID) throws {
        guard metadata?.sessionID == sessionID else { return }
        try discard()
    }

    /// Closes the active handle without changing session metadata, as the end
    /// of the process does. Recovery tests use it to model a fresh launch.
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
            throw TrackJournalError.io(error.publicLogText)
        }
    }

    /// Removes the journal and its metadata, whichever of them exist. The
    /// journal first: one left without its metadata comes back as a recording.
    func removeFiles() throws {
        for url in [journalURL, metadataURL] where try Self.isPresent(url) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Whether there is a file at `url`. Throws where the file system cannot
    /// say, which `fileExists` answers with "no": a journal taken for missing
    /// has its draft swept, and one taken for removed comes back.
    static func isPresent(_ url: URL) throws -> Bool {
        do {
            return try url.checkResourceIsReachable()
        } catch CocoaError.fileReadNoSuchFile {
            return false
        }
    }

    /// The records of an open journal: the file's, and after them the points
    /// it does not have yet.
    func openRecords() throws -> [RecordingPoint] {
        try takeBackOwedRecords()
        return try committedRecords() + pending
    }

    /// The file's records, without a tail that is still to be cut.
    func committedRecords() throws -> [RecordingPoint] {
        try Self.decodeRecords(Data(contentsOf: journalURL).prefix(Int(committedByteCount)))
    }

    /// Leaves the records after ``owedCutoff`` to be cut off the file.
    ///
    /// They are the file's tail, except that a widget fix merged late can sit
    /// behind a newer one. So any record behind the cut that is itself not
    /// after the cutoff goes back to the points to be written, ahead of them.
    func takeBackOwedRecords() throws {
        guard let cutoff = owedCutoff else { return }
        let records = try committedRecords()
        if let firstTaken = records.firstIndex(where: { $0.timestamp > cutoff }) {
            pending.insert(contentsOf: records[firstTaken...].filter { $0.timestamp <= cutoff }, at: 0)
            committedByteCount = UInt64(Self.headerByteCount + firstTaken * Self.recordByteCount)
            hasTailToCut = true
        }
        owedCutoff = nil
    }

    func writePending() throws {
        guard hasTailToCut || !pending.isEmpty else { return }
        guard let fileHandle else { throw TrackJournalError.io(String(localized: "The recording journal is closed.")) }
        if hasTailToCut {
            try fileHandle.truncate(atOffset: committedByteCount)
            try fileHandle.synchronize()
            hasTailToCut = false
        }
        while !pending.isEmpty {
            let points = pending.prefix(Self.maximumWriteSize)
            var bytes = Data()
            bytes.reserveCapacity(points.count * Self.recordByteCount)
            for point in points {
                bytes.append(Self.encode(point))
            }
            try appendRecords(bytes, to: fileHandle)
            pending.removeFirst(points.count)
            lastFlushAt = clock()
            isMetadataOwed = true
        }
    }

    /// Writes whole records after the last complete one. A write that fails is
    /// cut back to where the file ended, and a cut that fails too is made by
    /// the next call before it writes anything.
    ///
    /// The points stay pending until this returns, so a retry writes them
    /// again. A `synchronize()` that fails is cut back too: the bytes may be
    /// in the file, and leaving them would write the same fixes twice.
    func appendRecords(_ bytes: Data, to handle: any TrackJournalHandle) throws {
        do {
            try handle.write(contentsOf: bytes)
            try handle.synchronize()
        } catch {
            do {
                try handle.truncate(atOffset: committedByteCount)
            } catch {
                hasTailToCut = true
            }
            throw error
        }
        committedByteCount += UInt64(bytes.count)
    }

    /// The session's metadata, once the journal's header is found to name the
    /// same session and start time. Only the header is read, because this runs
    /// on every Resume, unless the metadata is lost and has to be made again
    /// from the records.
    ///
    /// Nothing writes it for being made again: until the recording changes,
    /// every read makes the same walk, paused from that read on.
    func matchedMetadata() throws -> TrackJournalMetadata {
        let reader = try FileHandle(forReadingFrom: journalURL)
        defer { try? reader.close() }
        let header = try Self.decodeHeader(reader.read(upToCount: Self.headerByteCount) ?? Data())
        guard let metadata = try storedMetadata() else {
            HikeRecorder.logger.error("A recording's metadata is lost, and was made again from its journal")
            return try TrackJournalMetadata(
                recovering: header.sessionID,
                startedAt: header.startedAt,
                from: Self.decodeRecords(Data(contentsOf: journalURL)),
                pausedAt: clock()
            )
        }
        guard header.sessionID == metadata.sessionID,
              header.startedAt.timeIntervalSince1970.isApproximatelyEqual(
                to: metadata.startedAt.timeIntervalSince1970,
                absoluteTolerance: Self.timestampMatchTolerance
              )
        else { throw TrackJournalError.invalidHeader }
        return metadata
    }

    /// The metadata on disk, or `nil` when it is lost: there is none, or what
    /// was read does not decode. One that cannot be read right now throws, and
    /// is left for a later read.
    func storedMetadata() throws -> TrackJournalMetadata? {
        guard try Self.isPresent(metadataURL) else { return nil }
        let data = try Data(contentsOf: metadataURL)
        return try? JSONDecoder().decode(TrackJournalMetadata.self, from: data)
    }

    /// Changes the open session's metadata, for the next ``flush()`` to write.
    func changeMetadata(_ change: (inout TrackJournalMetadata) -> Void) throws {
        guard var metadata else { throw TrackJournalError.io(String(localized: "No recording session is open.")) }
        change(&metadata)
        self.metadata = metadata
        isMetadataOwed = true
    }

    func writeMetadata() throws {
        guard isMetadataOwed, var metadata else { return }
        metadata.lastUpdatedAt = clock()
        try JSONEncoder().encode(metadata).write(to: metadataURL, options: .atomic)
        self.metadata = metadata
        isMetadataOwed = false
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
                    // for an absent height, and an infinity a glitched
                    // barometer left would reach `Hike.route` and poison the
                    // elevation chart and the exported `<ele>`.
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
