//
//  CommunityReviewDatabase.swift
//  OpenHikes
//
//  What the reviewer's queue, publishing, declining and every paged browse
//  query ask the public database for, as a seam a suite can script.
//
//  What the queue gets right is spread over several requests, so a stub of the
//  whole transport would prove nothing. Under this one the real records and
//  queries are built, and a script refuses exactly the request a suite wants
//  refused.
//
//  **A suite may call only what goes through it.** The two takedowns take a
//  `deleting:` closure instead. Opening a submission and editing its
//  photographs reach the database directly.
//

import CloudKit
import Foundation

/// The reads, the save and the delete behind the reviewer's queue.
/// `@concurrent`, as every requirement of ``CommunityTransporting`` is.
nonisolated protocol CommunityReviewDatabase: Sendable {
    /// Where the next page of a query starts. Not CloudKit's own type, because
    /// a `CKQueryOperation.Cursor` has no initializer a suite could call.
    associatedtype Cursor: Sendable

    /// One page of a query, and where the next one starts, when there is one.
    typealias Page = (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: Cursor?)

    @concurrent
    func records(matching query: CKQuery, resultsLimit: Int) async throws -> Page

    @concurrent
    func records(continuingMatchFrom cursor: Cursor, resultsLimit: Int) async throws -> Page

    @concurrent
    func records(
        for ids: [CKRecord.ID],
        desiredKeys: [CKRecord.FieldKey]
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>]

    @concurrent
    func save(_ record: CKRecord) async throws -> CKRecord

    @concurrent
    func deleteRecord(withID id: CKRecord.ID) async throws -> CKRecord.ID
}

/// The public database of the app's container.
nonisolated struct CloudKitReviewDatabase: CommunityReviewDatabase {
    typealias Cursor = CKQueryOperation.Cursor

    let containerIdentifier: String

    /// Built on every call and not held (`CloudKitCommunityTransport.swift`'s
    /// header).
    private var database: CKDatabase {
        CKContainer(identifier: containerIdentifier).publicCloudDatabase
    }

    @concurrent
    func records(matching query: CKQuery, resultsLimit: Int) async throws -> Page {
        try await database.records(matching: query, resultsLimit: resultsLimit)
    }

    @concurrent
    func records(
        continuingMatchFrom cursor: Cursor,
        resultsLimit: Int
    ) async throws -> Page {
        try await database.records(continuingMatchFrom: cursor, resultsLimit: resultsLimit)
    }

    @concurrent
    func records(
        for ids: [CKRecord.ID],
        desiredKeys: [CKRecord.FieldKey]
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        try await database.records(for: ids, desiredKeys: desiredKeys)
    }

    @concurrent
    func save(_ record: CKRecord) async throws -> CKRecord {
        try await database.save(record)
    }

    @concurrent
    func deleteRecord(withID id: CKRecord.ID) async throws -> CKRecord.ID {
        try await database.deleteRecord(withID: id)
    }
}
