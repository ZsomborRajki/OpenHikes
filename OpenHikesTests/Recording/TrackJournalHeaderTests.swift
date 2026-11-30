//
//  TrackJournalHeaderTests.swift
//  OpenHikesTests
//
//  A journal whose header names another session than its metadata does is
//  refused by both entry points that read it (#1756): recovery's full read
//  and the header-only check Resume makes before appending.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Track journal: a header naming another session")
struct TrackJournalHeaderTests {
    /// Where the session's UUID sits in the 64-byte header.
    private static let sessionIDBytes = 8..<24
    /// Where the start time's bit pattern sits in the header.
    private static let startedAtBytes = 24..<32

    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    private func sandbox() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("recording-journal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// A closed journal holding one point, its header's bytes in `range`
    /// replaced with `bytes`.
    private func journal(
        in directory: URL,
        replacing range: Range<Int>,
        with bytes: [UInt8]
    ) async throws -> TrackJournal {
        let journal = TrackJournal(directory: directory)
        try await journal.start(sessionID: UUID(), startedAt: start)
        try await journal.append(
            RecordingPoint(latitude: 47.63, longitude: 12.86, timestamp: start, horizontalAccuracy: 8)
        )
        try await journal.close()

        var data = try Data(contentsOf: journal.journalURL)
        data.replaceSubrange(range, with: bytes)
        try data.write(to: journal.journalURL, options: .atomic)
        return TrackJournal(directory: directory)
    }

    private func anotherSessionID() -> [UInt8] {
        withUnsafeBytes(of: UUID().uuid) { Array($0) }
    }

    private func anotherStartTime() -> [UInt8] {
        let bits = start.addingTimeInterval(1).timeIntervalSince1970.bitPattern.littleEndian
        return withUnsafeBytes(of: bits) { Array($0) }
    }

    @Test("loading refuses a header naming another session")
    func loadingRefusesAnotherSession() async throws {
        let directory = try sandbox()
        defer { try? FileManager.default.removeItem(at: directory) }
        let recovered = try await journal(in: directory, replacing: Self.sessionIDBytes, with: anotherSessionID())

        await #expect(throws: TrackJournalError.invalidHeader) {
            _ = try await recovered.loadSession()
        }
    }

    @Test("reopening refuses a header naming another session")
    func reopeningRefusesAnotherSession() async throws {
        let directory = try sandbox()
        defer { try? FileManager.default.removeItem(at: directory) }
        let recovered = try await journal(in: directory, replacing: Self.sessionIDBytes, with: anotherSessionID())

        await #expect(throws: TrackJournalError.invalidHeader) {
            try await recovered.reopenForAppending()
        }
    }

    @Test("loading and reopening refuse a header naming another start time")
    func bothRefuseAnotherStartTime() async throws {
        let directory = try sandbox()
        defer { try? FileManager.default.removeItem(at: directory) }
        let recovered = try await journal(in: directory, replacing: Self.startedAtBytes, with: anotherStartTime())

        await #expect(throws: TrackJournalError.invalidHeader) {
            _ = try await recovered.loadSession()
        }
        await #expect(throws: TrackJournalError.invalidHeader) {
            try await recovered.reopenForAppending()
        }
    }

    @Test("a matching header still reopens and loads every point")
    func matchingHeaderReopens() async throws {
        let directory = try sandbox()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = TrackJournal(directory: directory)
        let sessionID = UUID()
        try await original.start(sessionID: sessionID, startedAt: start)
        try await original.append(
            RecordingPoint(latitude: 47.63, longitude: 12.86, timestamp: start, horizontalAccuracy: 8)
        )
        try await original.close()

        let recovered = TrackJournal(directory: directory)
        try await recovered.reopenForAppending()
        let session = try #require(try await recovered.loadSession())
        #expect(session.metadata.sessionID == sessionID)
        #expect(session.points.count == 1)
    }
}
