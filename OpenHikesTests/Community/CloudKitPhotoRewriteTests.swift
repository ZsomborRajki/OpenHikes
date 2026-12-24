//
//  CloudKitPhotoRewriteTests.swift
//  OpenHikesTests
//
//  The one edit of a submission: the photographs a reviewer struck off, which
//  nobody has another copy of once it lands.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Review: striking photographs off a submission")
struct CloudKitPhotoRewriteTests {
    /// The two kinds of submission, over the fields each holds its photographs
    /// in.
    nonisolated enum Kind: CaseIterable, Sendable {
        case hike, photographs

        var photos: String {
            self == .hike ? CommunitySchema.Submission.photos : CommunitySchema.PhotoSubmission.photos
        }

        var pins: String {
            self == .hike ? CommunitySchema.Submission.photoPins : CommunitySchema.PhotoSubmission.photoPins
        }

        /// The one field the edit fetches.
        var cheapField: String {
            self == .hike ? CommunitySchema.Submission.title : CommunitySchema.PhotoSubmission.authorName
        }

        var recordType: String {
            self == .hike ? CommunitySchema.submissionType : CommunitySchema.photoSubmissionType
        }
    }

    /// What a submission holds of its photographs, by the names of the files.
    private struct Held: Equatable {
        var photos: [String]
        var pins: [CommunityPhotoPin]

        @MainActor
        init(_ kind: Kind, in database: ScriptedCommunityDatabase) throws {
            let record = try #require(database.record(named: name))
            photos = (record[kind.photos] as? [CKAsset] ?? []).compactMap { $0.fileURL?.lastPathComponent }
            pins = CloudKitCommunityTransport.decodePins(in: record, field: kind.pins)
        }
    }

    nonisolated private static let name = "submission-1"
    nonisolated private static let photoCount = 3

    private let folder: URL
    private var staging: URL { folder.appending(path: "staging", directoryHint: .isDirectory) }
    /// Every photograph of the submission, as the review screen holds it.
    private let photographs: [CommunityKeptPhoto]

    init() throws {
        folder = try Scratch.folder()
        photographs = try (0..<Self.photoCount).map { [folder] index in
            let file = folder.appending(path: "photo-\(index).jpeg")
            try Data("photo \(index)".utf8).write(to: file)
            return CommunityKeptPhoto(
                pin: CommunityPhotoPin(
                    capturedAt: Date(timeIntervalSince1970: Double(index)),
                    coordinate: nil
                ),
                fileURL: file
            )
        }
    }

    /// A database with one submission of `kind`, holding ``photographs``.
    private func database(holding kind: Kind) throws -> ScriptedCommunityDatabase {
        let records = kind == .hike ? ReviewQueueFixture.hike(Self.name) : ReviewQueueFixture.photos(Self.name)
        let pins = folder.appending(path: "pins.json")
        try JSONEncoder().encode(photographs.map(\.pin)).write(to: pins)
        records[0][kind.pins] = CKAsset(fileURL: pins)
        records[0][kind.photos] = photographs.map { CKAsset(fileURL: $0.fileURL) }
        return ScriptedCommunityDatabase(records: records)
    }

    private func keepOnly(
        _ kept: [CommunityKeptPhoto],
        of kind: Kind,
        in database: ScriptedCommunityDatabase
    ) async throws {
        switch kind {
        case .hike:
            try await database.transport.keepOnlyPhotos(kept, of: .stub(submissionID: Self.name), staging: staging)
        case .photographs:
            var pending = CommunityPendingPhotos.stub()
            pending.photoSubmissionID = Self.name
            try await database.transport.keepOnlyPhotos(kept, ofPending: pending, staging: staging)
        }
    }

    /// What `keepOnly` fails with, after which the submission has to hold every
    /// photograph it had.
    private func failure(of kind: Kind, in database: ScriptedCommunityDatabase) async throws -> (any Error)? {
        let before = try Held(kind, in: database)
        let failure = await #expect(throws: (any Error).self) {
            try await keepOnly([photographs[0]], of: kind, in: database)
        }
        #expect(try Held(kind, in: database) == before)
        return failure
    }

    // MARK: - What is written

    @Test("only the kept photographs stay, each with its own pin", arguments: Kind.allCases)
    func keepsTheChosen(kind: Kind) async throws {
        let database = try database(holding: kind)
        let others = try #require(database.record(named: Self.name)).allKeys()
            .filter { $0 != kind.photos && $0 != kind.pins }

        try await keepOnly([photographs[0], photographs[2]], of: kind, in: database)

        let held = try Held(kind, in: database)
        #expect(held.photos == ["photo-0.jpeg", "photo-2.jpeg"])
        #expect(held.pins == [photographs[0].pin, photographs[2].pin])
        let record = try #require(database.record(named: Self.name))
        #expect(!others.isEmpty)
        #expect(others.allSatisfy { record[$0] != nil }, "the fields that were not fetched stay")
        #expect(database.requests == [
            .fetch(recordNames: [Self.name], desiredKeys: [kind.cheapField]),
            .modify(saving: [Self.name], deleting: [], savePolicy: .changedKeys, atomically: true),
        ])
    }

    @Test("a submission with every photograph struck off has neither field", arguments: Kind.allCases)
    func emptied(kind: Kind) async throws {
        let database = try database(holding: kind)

        try await keepOnly([], of: kind, in: database)

        let record = try #require(database.record(named: Self.name))
        #expect(record[kind.photos] == nil)
        #expect(record[kind.pins] == nil)
        #expect(record[kind.cheapField] != nil)
    }

    // MARK: - Somebody else at the same record

    /// Another reviewer's edit lands after this one has read the submission.
    /// The two photo fields are this edit's, both of them, and the field it
    /// read is not put back to what it read.
    @Test("a submission changed since it was read keeps the rest of the change", arguments: Kind.allCases)
    func changedUnderneath(kind: Kind) async throws {
        let database = try database(holding: kind)
        database.afterNextFetch { records in
            records[0][kind.cheapField] = "Corrected"
            records[0][kind.photos] = nil
            records[0][kind.pins] = nil
        }

        try await keepOnly([photographs[1]], of: kind, in: database)

        let held = try Held(kind, in: database)
        #expect(held.photos == ["photo-1.jpeg"])
        #expect(held.pins == [photographs[1].pin])
        #expect(database.record(named: Self.name)?[kind.cheapField] as? String == "Corrected")
    }

    @Test("a submission deleted since it was read is said to be gone, and is not made again", arguments: Kind.allCases)
    func deletedUnderneath(kind: Kind) async throws {
        let database = try database(holding: kind)
        database.afterNextFetch { $0.removeAll() }

        await #expect(throws: CommunityFailure.noLongerAvailable) {
            try await keepOnly([photographs[0]], of: kind, in: database)
        }
        #expect(!database.contains(Self.name))
    }

    // MARK: - Failures

    /// The request goes through and its one record does not, which `throws`
    /// says nothing about.
    @Test("a record the server refuses is a failure, though the request was answered", arguments: Kind.allCases, [
        (CKError(.permissionFailure), CommunityFailure.notPermitted),
        (CKError(.networkFailure), .unreachable),
        (CKError(.serverRecordChanged), .unavailable(CKError(.serverRecordChanged).localizedDescription)),
    ])
    func refusedRecord(kind: Kind, answer: (error: CKError, expected: CommunityFailure)) async throws {
        let database = try database(holding: kind)
        database.refuseSaves(of: kind.recordType, with: answer.error)

        #expect(try await failure(of: kind, in: database) as? CommunityFailure == answer.expected)
    }

    @Test("a request that fails is a failure", arguments: Kind.allCases, [
        (CKError(.permissionFailure), CommunityFailure.notPermitted),
        (CKError(.networkFailure), .unreachable),
        (
            CKError.partialFailure([name: CKError(.permissionFailure)]),
            .unavailable(CKError.partialFailure([name: CKError(.permissionFailure)]).localizedDescription)
        ),
    ])
    func refusedRequest(kind: Kind, answer: (error: CKError, expected: CommunityFailure)) async throws {
        let database = try database(holding: kind)
        database.refuseEdits(with: answer.error)

        #expect(try await failure(of: kind, in: database) as? CommunityFailure == answer.expected)
    }

    @Test("a submission that cannot be read is not written to", arguments: Kind.allCases)
    func unreadable(kind: Kind) async throws {
        let gone = try database(holding: kind)
        gone.refuseFetch(of: Self.name, with: CKError(.unknownItem))
        #expect(try await failure(of: kind, in: gone) as? CommunityFailure == .noLongerAvailable)

        let leftOut = try database(holding: kind)
        leftOut.leaveOut(Self.name)
        #expect(try await failure(of: kind, in: leftOut) as? CommunityFailure == .noLongerAvailable)

        let unreachable = try database(holding: kind)
        unreachable.refuseFetches(with: CKError(.networkFailure))
        #expect(try await failure(of: kind, in: unreachable) as? CommunityFailure == .unreachable)

        for database in [gone, leftOut, unreachable] { #expect(database.requests.count == 1) }
    }

    @Test("a cancelled request is a cancellation, wherever it stops", arguments: Kind.allCases)
    func cancelled(kind: Kind) async throws {
        let reading = try database(holding: kind)
        reading.refuseFetches(with: CKError(.operationCancelled))
        #expect(try await failure(of: kind, in: reading) is CancellationError)

        let writing = try database(holding: kind)
        writing.refuseEdits(with: CKError(.operationCancelled))
        #expect(try await failure(of: kind, in: writing) is CancellationError)
    }

    /// Without the pins' file the two fields would not describe each other.
    @Test("pins that cannot be staged write nothing", arguments: Kind.allCases)
    func unwritableStaging(kind: Kind) async throws {
        let database = try database(holding: kind)
        // A file where the directory goes.
        try Data().write(to: staging)

        guard case .unavailable? = try await failure(of: kind, in: database) as? CommunityFailure else {
            Issue.record("the staging failure is not the app's own")
            return
        }
        #expect(database.requests == [.fetch(recordNames: [Self.name], desiredKeys: [kind.cheapField])])
    }
}
