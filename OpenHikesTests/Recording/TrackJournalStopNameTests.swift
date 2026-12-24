//
//  TrackJournalStopNameTests.swift
//  OpenHikesTests
//
//  The names Stop leaves in the journal's metadata, which has no version of
//  its own: a build that writes them and one that does not each read the
//  other's.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Track journal: the names Stop was told")
struct TrackJournalStopNameTests {
    /// The metadata as version 1.8.1 declares it, for its side of the read.
    private struct EarlierMetadata: Codable {
        let sessionID: UUID
        let startedAt: Date
        var endedAt: Date?
        var lastUpdatedAt: Date
        var pausedIntervals: [RecordingPauseInterval]
        var title: String?
    }

    private let start = Date(timeIntervalSince1970: 1_750_000_000)
    private let end = Date(timeIntervalSince1970: 1_750_000_600)

    /// A stopped walk's journal, and what its metadata file holds.
    private func stoppedJournal(in directory: URL) async throws -> TrackJournal {
        let journal = TrackJournal(directory: directory)
        try await journal.start(sessionID: UUID(), startedAt: start)
        try await journal.append(
            RecordingPoint(latitude: 47.63, longitude: 12.86, timestamp: start, horizontalAccuracy: 8)
        )
        try await journal.finish(at: end, customName: "Ridge at Dawn", offeredTitle: "Morning Hike")
        return journal
    }

    @Test("both names are read back by the next launch")
    func namesAreReadBack() async throws {
        let directory = try Scratch.folder()
        _ = try await stoppedJournal(in: directory)

        let metadata = try #require(try await TrackJournal(directory: directory).loadSession()).metadata

        #expect(metadata.customName == "Ridge at Dawn")
        #expect(metadata.offeredTitle == "Morning Hike")
        #expect(metadata.endedAt == end)
    }

    @Test("a journal version 1.8.1 ended is read, with no name")
    func earlierJournalIsRead() async throws {
        let directory = try Scratch.folder()
        let journal = try await stoppedJournal(in: directory)
        let written = try JSONDecoder().decode(EarlierMetadata.self, from: Data(contentsOf: journal.metadataURL))
        try JSONEncoder().encode(written).write(to: journal.metadataURL)

        let session = try #require(try await TrackJournal(directory: directory).loadSession())

        #expect(session.points.count == 1)
        #expect(session.metadata.endedAt == end)
        #expect(session.metadata.customName == nil)
        #expect(session.metadata.offeredTitle == nil)
    }

    @Test("version 1.8.1 reads a journal with both names")
    func earlierVersionReadsThis() async throws {
        let journal = try await stoppedJournal(in: Scratch.folder())

        let metadata = try JSONDecoder().decode(EarlierMetadata.self, from: Data(contentsOf: journal.metadataURL))

        #expect(metadata.endedAt == end)
        #expect(metadata.title == nil, "a name of its own meaning, which this build does not write")
    }
}
