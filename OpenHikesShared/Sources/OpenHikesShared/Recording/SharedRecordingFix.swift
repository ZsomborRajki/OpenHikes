//
//  SharedRecordingFix.swift
//  OpenHikesShared
//
//  Widget-sourced location anchors. The widget owns pending-fixes.json; the
//  app consumes entries by id after they have landed safely in TrackJournal.
//

import Darwin
import Foundation

public struct SharedRecordingFix: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var sessionID: UUID
    public var latitude: Double
    public var longitude: Double
    public var timestamp: Date
    public var elevation: Double?
    public var horizontalAccuracy: Double
    public var course: Double?
    public var speed: Double?

    public init(
        sessionID: UUID,
        latitude: Double,
        longitude: Double,
        timestamp: Date,
        horizontalAccuracy: Double,
        id: UUID = UUID(),
        elevation: Double? = nil,
        course: Double? = nil,
        speed: Double? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.elevation = elevation
        self.horizontalAccuracy = horizontalAccuracy
        self.course = course
        self.speed = speed
    }
}

enum SharedRecordingStoreError: LocalizedError, Sendable {
    case containerUnavailable

    var errorDescription: String? { "The shared recording container is unavailable." }
}

struct PendingRecordingFixStore: Sendable {
    static let maximumEntryCount = 200

    let directory: URL

    private var fixesURL: URL {
        directory.appendingPathComponent("pending-fixes.json")
    }

    private var lockURL: URL {
        directory.appendingPathComponent("pending-fixes.lock")
    }

    private var samplingURL: URL {
        directory.appendingPathComponent("widget-sampling.json")
    }

    init(directory: URL) {
        self.directory = directory
    }

    // periphery:ignore - exercised by `OpenHikesShared/Tests`, a SwiftPM
    // target the Xcode-scheme scan does not index.
    func append(_ fix: SharedRecordingFix) throws {
        try withExclusiveLock { try appendUnlocked(fix) }
    }

    @discardableResult func append(
        _ fix: SharedRecordingFix,
        validatingRecordingAt recordingURL: URL
    ) throws -> Bool {
        try withExclusiveLock {
            guard let recording = try recordingUnlocked(at: recordingURL),
                  recording.sessionID == fix.sessionID,
                  recording.isCapturingFixes else { return false }
            try appendUnlocked(fix)
            return true
        }
    }

    func saveRecording(
        _ snapshot: SharedRecordingSnapshot,
        to recordingURL: URL
    ) throws {
        try withExclusiveLock { try write(snapshot, to: recordingURL) }
    }

    func load() throws -> [SharedRecordingFix] {
        try withExclusiveLock { try loadUnlocked() }
    }

    func remove(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        try withExclusiveLock {
            try writeOrRemove(loadUnlocked().filter { !ids.contains($0.id) }, at: fixesURL)
        }
    }

    func claimSample(
        sessionID: UUID,
        at date: Date,
        minimumInterval: TimeInterval
    ) throws -> Bool {
        try withExclusiveLock {
            var samples = try loadSamplingUnlocked()
            let key = sessionID.uuidString
            if let previous = samples[key],
               date.timeIntervalSince(previous) < minimumInterval { return false }
            samples[key] = date
            try write(samples, to: samplingURL)
            return true
        }
    }

    func clear(sessionID: UUID? = nil) throws {
        try withExclusiveLock { try clearPendingUnlocked(sessionID: sessionID) }
    }

    /// A snapshot that cannot be read names no session, so it cannot be
    /// another recording's, and it goes: nothing else would ever remove it.
    func clearRecordingState(
        recordingURL: URL,
        sessionID: UUID? = nil
    ) throws {
        try withExclusiveLock {
            let recorded = sessionID == nil ? nil : (try? recordingUnlocked(at: recordingURL))?.sessionID
            if recorded == nil || recorded == sessionID { try removeFile(at: recordingURL) }
            try clearPendingUnlocked(sessionID: sessionID)
        }
    }

    private func appendUnlocked(_ fix: SharedRecordingFix) throws {
        var fixes = try loadUnlocked()
        fixes.removeAll { $0.id == fix.id }
        fixes.append(fix)
        try write(fixes.suffix(Self.maximumEntryCount), to: fixesURL)
    }

    private func clearPendingUnlocked(sessionID: UUID?) throws {
        guard let sessionID else {
            try removeFile(at: fixesURL)
            try removeFile(at: samplingURL)
            return
        }
        try writeOrRemove(loadUnlocked().filter { $0.sessionID != sessionID }, at: fixesURL)
        var samples = try loadSamplingUnlocked()
        samples.removeValue(forKey: sessionID.uuidString)
        try writeOrRemove(samples, at: samplingURL)
    }

    private func loadUnlocked() throws -> [SharedRecordingFix] {
        try read(from: fixesURL) ?? []
    }

    private func loadSamplingUnlocked() throws -> [String: Date] {
        try read(from: samplingURL) ?? [:]
    }

    /// The snapshot at `url`, or `nil` where there is none or it is another
    /// version's. One that cannot be decoded throws, because the append path
    /// has a fix in hand and has to know it was not kept.
    private func recordingUnlocked(at url: URL) throws -> SharedRecordingSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let file = url.lastPathComponent
        do {
            let data = try Data(contentsOf: url)
            let found = try JSONDecoder().decode(SharedPayloadVersionPeek.self, from: data).schemaVersion
            let supported = SharedRecordingSnapshot.currentSchemaVersion
            guard found == supported else {
                SharedStoreDiagnostics.report(
                    .unsupportedSchemaVersion(file: file, found: found, supported: supported)
                )
                return nil
            }
            return try JSONDecoder().decode(SharedRecordingSnapshot.self, from: data)
        } catch {
            SharedStoreDiagnostics.report(
                .decodeFailed(file: file, detail: SharedStoreDiagnostics.describe(error))
            )
            throw error
        }
    }

    /// The value in the file at `url`, or `nil` where there is none.
    private func read<Value: Decodable>(from url: URL) throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    /// Writes `values`, or removes the file once there are none.
    private func writeOrRemove(_ values: some Encodable & Collection, at url: URL) throws {
        if values.isEmpty {
            try removeFile(at: url)
        } else {
            try write(values, to: url)
        }
    }

    private func removeFile(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    private func withExclusiveLock<Result>(
        _ operation: () throws -> Result
    ) throws -> Result {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let descriptor = open(
            lockURL.path(percentEncoded: false),
            O_CREAT | O_RDWR,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else { throw Self.lastPOSIXError() }
        defer { close(descriptor) }

        guard flock(descriptor, LOCK_EX) == 0 else { throw Self.lastPOSIXError() }
        defer { _ = flock(descriptor, LOCK_UN) }
        return try operation()
    }

    private static func lastPOSIXError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
