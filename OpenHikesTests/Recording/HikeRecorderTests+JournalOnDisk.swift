//
//  HikeRecorderTests+JournalOnDisk.swift
//  OpenHikesTests
//
//  A recording under way while the app is updated is a journal an earlier
//  build wrote. The bytes here were written by one and are never made again
//  from the code under test, which would only show that it reads itself.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension HikeRecorderTests {
    /// Three fixes, a pause from 25 s to 85 s, and three fixes more.
    private static let journalBytes = """
    T1RSSwEAAAAPHi08S1ppeIeWpbTD0uHwAAAAYLgT2kEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAHE9Ctej0EdAuB6F\
    61G4KUAAAABguBPaQQAAFkQAAABBAABwQZqZmT8AAAAA1ZrmHafQR0C4HoXrUbgpQAAAgGK4E9pBAIAYRAAAAEEAAHBBmpmZPwAA\
    AAA4+MJkqtBHQLgehetRuClAAAAAZbgT2kEAAMB/AAAAQQAAcEGamZk/AAAAAPGFyVTB0EdAuB6F61G4KUAAAIB2uBPaQQCALEQA\
    AABBAABwQZqZmT8BAAAAVOOlm8TQR0C4HoXrUbgpQAAAAHm4E9pBAAAvRAAAAEEAAHBBmpmZPwAAAAC4QILix9BHQLgehetRuClA\
    AACAe7gT2kEAgDFEAAAAQQAAcEGamZk/AAAAAA==
    """

    private static let metadataFields = """
    "sessionID":"0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0","startedAt":771692800,"lastUpdatedAt":771692817,\
    "pausedIntervals":[{"startedAt":771692825,"endedAt":771692885}]
    """

    @Test("a journal an earlier build left open is carried on and saved whole", arguments: [
        "", #","title":"A Walk""#,
    ])
    func journalOfAnEarlierBuild(titleField: String) async throws {
        let journal = TrackJournal(directory: directory, clock: clock.read)
        let start = clock.now
        let bytes = try #require(Data(base64Encoded: Self.journalBytes))
        try bytes.write(to: journal.journalURL)
        try Data("{\(Self.metadataFields)\(titleField)}".utf8).write(to: journal.metadataURL)

        let session = try #require(try await journal.loadSession())
        let sessionID = try #require(UUID(uuidString: "0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0"))
        let seconds: [TimeInterval] = [0, 10, 20, 90, 100, 110]
        #expect(session.metadata.sessionID == sessionID)
        #expect(session.metadata.startedAt == start)
        #expect(session.points.map(\.timestamp) == seconds.map(start.addingTimeInterval))
        #expect(session.points.map(\.elevation) == [600, 610, nil, 690, 700, 710])
        #expect(session.points.map { $0.flags.contains(.resumed) } == [false, false, false, true, false, false])
        #expect(session.metadata.pausedIntervals == [
            RecordingPauseInterval(startedAt: start.addingTimeInterval(25), endedAt: start.addingTimeInterval(85)),
        ])

        clock.advance(by: 120)
        let recorder = makeRecorder()
        await recorder.recoverOpenSession()
        #expect(recorder.phase == .recording)
        source.deliver(fix(latitude: 47.6312))
        let hike = try await recorder.stop()

        #expect(hike.id == sessionID)
        #expect(!hike.isRecording)
        #expect(hike.route.map(\.timestamp) == (seconds + [120]).map(start.addingTimeInterval))
        #expect(hike.route.map { $0.boundary == .paused } == [false, false, false, true, false, false, false])
        #expect(!FileManager.default.fileExists(atPath: journal.journalURL.path))
    }
}
