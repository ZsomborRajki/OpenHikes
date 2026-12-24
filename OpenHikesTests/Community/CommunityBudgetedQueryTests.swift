//
//  CommunityBudgetedQueryTests.swift
//  OpenHikesTests
//
//  The one paged loop every budgeted public-database query runs through,
//  browsing and contributed photographs alike, over a scripted database.
//

import CloudKit
import Foundation
@testable import OpenHikes
import Testing

/// What ``CloudKitCommunityTransport/collect(_:limit:excluding:in:reason:decoding:)``
/// spends, which the answer alone cannot show: one request and four look the
/// same from outside. ``CommunityPageBudgetTests`` holds the rule; these hold
/// the loop that is meant to follow it, against ``ScriptedCommunityDatabase``,
/// since no suite may reach the public database.
@Suite("Community: budgeted query paging")
struct CommunityBudgetedQueryTests {
    /// A row with nothing but the author a block is applied to.
    nonisolated struct Row: CommunityBlockableRow, Equatable {
        static let authorField = "authorID"

        let name: String
        let authorID: String

        var blockableAuthorID: String? { authorID }

        init?(record: CKRecord) {
            guard let author = record[Self.authorField] as? String else { return nil }
            name = record.recordID.recordName
            authorID = author
        }
    }

    /// The query the scripted database answers in full: every notice, in the
    /// order they were added. Which record type stands in does not matter to
    /// the loop; this is the one the script reads without a predicate.
    private static let query = CKQuery(
        recordType: CommunitySchema.noticeType,
        predicate: NSPredicate(value: true)
    )

    /// `count` records by `author`, named `<author>-<n>`.
    private static func records(by author: String, count: Int) -> [CKRecord] {
        (0..<count).map { index in
            let record = CKRecord(
                recordType: CommunitySchema.noticeType,
                recordID: CKRecord.ID(recordName: "\(author)-\(index)")
            )
            record[Row.authorField] = author
            return record
        }
    }

    private static func collect(
        limit: Int,
        excluding: Set<String>,
        in database: ScriptedCommunityDatabase
    ) async throws -> [Row] {
        try await CloudKitCommunityTransport.collect(
            query,
            limit: limit,
            excluding: excluding,
            in: database,
            reason: "a test",
            decoding: Row.init(record:)
        )
    }

    @Test("a hiker who blocked nobody pays one request")
    func oneRequestWithoutBlocks() async throws {
        let database = ScriptedCommunityDatabase(records: Self.records(by: "anna", count: 10))

        let rows = try await Self.collect(limit: 3, excluding: [], in: database)

        #expect(rows.map(\.name) == ["anna-0", "anna-1", "anna-2"])
        #expect(database.requests == [.query(recordType: CommunitySchema.noticeType, resultsLimit: 3)])
    }

    @Test("a first page of blocked authors with a cursor asks for the next one")
    func blockedPageBuysAnother() async throws {
        let database = ScriptedCommunityDatabase(
            records: Self.records(by: "blocked", count: 3) + Self.records(by: "anna", count: 2)
        )

        let rows = try await Self.collect(limit: 3, excluding: ["blocked"], in: database)

        #expect(rows.map(\.name) == ["anna-0", "anna-1"])
        #expect(database.requests.count == 2)
    }

    @Test("paging stops at the budget's request ceiling")
    func stopsAtTheCeiling() async throws {
        let limit = 3
        let ceiling = CommunityPageBudget<Row>.maxRequests
        let database = ScriptedCommunityDatabase(
            records: Self.records(by: "blocked", count: limit * (ceiling + 2))
                + Self.records(by: "anna", count: 1)
        )

        let rows = try await Self.collect(limit: limit, excluding: ["blocked"], in: database)

        #expect(rows.isEmpty)
        #expect(database.requests.count == ceiling)
    }

    @Test("a record that cannot be read costs that row alone")
    func unreadableRowIsDropped() async throws {
        let unreadable = CKRecord(
            recordType: CommunitySchema.noticeType,
            recordID: CKRecord.ID(recordName: "no-author")
        )
        let database = ScriptedCommunityDatabase(records: [unreadable] + Self.records(by: "anna", count: 2))

        let rows = try await Self.collect(limit: 3, excluding: [], in: database)

        #expect(rows.map(\.name) == ["anna-0", "anna-1"])
    }

    @Test("a cancelled request asks the database for nothing")
    func cancelledRequestAsksNothing() async throws {
        let database = ScriptedCommunityDatabase(records: Self.records(by: "anna", count: 3))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await Self.collect(limit: 3, excluding: [], in: database)
        }

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(database.requests.isEmpty)
    }
}
