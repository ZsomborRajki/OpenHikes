//
//  CommunityDatabase.swift
//  OpenHikes
//
//  Everything the community feature asks CloudKit for, as the one seam a suite
//  scripts.
//
//  It sits under ``CloudKitCommunityTransport``, because what an upload, a
//  review or a takedown gets right is spread over several requests, and a stub
//  of the whole transport would prove nothing. Under this one the real records
//  and queries are built, and a script refuses exactly the request a suite
//  wants refused.
//

import CloudKit
import Foundation

/// The public database, and the account that saves to it. Each requirement is
/// CloudKit's own call: whatever is decided about one belongs in the transport,
/// where a suite sees it.
nonisolated protocol CommunityDatabase: Sendable {
    /// Where the next page of a query starts. Not CloudKit's own type, because
    /// a `CKQueryOperation.Cursor` has no initializer a suite could call.
    associatedtype Cursor: Sendable

    /// One page of a query, and where the next one starts, when there is one.
    typealias Page = (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: Cursor?)

    @concurrent
    func accountStatus() async throws -> CKAccountStatus

    @concurrent
    func records(matching query: CKQuery, resultsLimit: Int) async throws -> Page

    @concurrent
    func records(continuingMatchFrom cursor: Cursor, resultsLimit: Int) async throws -> Page

    @concurrent
    func record(for id: CKRecord.ID) async throws -> CKRecord

    /// Every field of each, which downloads the assets.
    @concurrent
    func records(for ids: [CKRecord.ID]) async throws -> [CKRecord.ID: Result<CKRecord, any Error>]

    @concurrent
    func records(
        for ids: [CKRecord.ID],
        desiredKeys: [CKRecord.FieldKey]
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>]

    @concurrent
    func save(_ record: CKRecord) async throws -> CKRecord

    @concurrent
    func modifyRecords(
        saving records: [CKRecord],
        deleting ids: [CKRecord.ID],
        savePolicy: CKModifyRecordsOperation.RecordSavePolicy,
        atomically: Bool
    ) async throws -> (
        saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
        deleteResults: [CKRecord.ID: Result<Void, any Error>]
    )

    @concurrent
    func deleteRecord(withID id: CKRecord.ID) async throws -> CKRecord.ID
}

/// The public database of the app's container.
nonisolated struct CloudKitCommunityDatabase: CommunityDatabase {
    typealias Cursor = CKQueryOperation.Cursor

    /// The container the mirrored store uses too. Its public database is
    /// another database, not another container.
    var containerIdentifier = CloudSyncCoordinator.containerIdentifier

    /// Built on every call and not held. The first `CKContainer(identifier:)`
    /// in a process loads CloudKit and shakes hands with its daemon
    /// synchronously, seconds on a fresh install, so it has to happen off the
    /// main thread, where every call here runs. CloudKit hands back the same
    /// instance after that.
    private var container: CKContainer { CKContainer(identifier: containerIdentifier) }

    private var database: CKDatabase { container.publicCloudDatabase }

    @concurrent
    func accountStatus() async throws -> CKAccountStatus {
        try await container.accountStatus()
    }

    @concurrent
    func records(matching query: CKQuery, resultsLimit: Int) async throws -> Page {
        try await database.records(matching: query, resultsLimit: resultsLimit)
    }

    @concurrent
    func records(continuingMatchFrom cursor: Cursor, resultsLimit: Int) async throws -> Page {
        try await database.records(continuingMatchFrom: cursor, resultsLimit: resultsLimit)
    }

    @concurrent
    func record(for id: CKRecord.ID) async throws -> CKRecord {
        try await database.record(for: id)
    }

    @concurrent
    func records(for ids: [CKRecord.ID]) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        try await database.records(for: ids)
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
    func modifyRecords(
        saving records: [CKRecord],
        deleting ids: [CKRecord.ID],
        savePolicy: CKModifyRecordsOperation.RecordSavePolicy,
        atomically: Bool
    ) async throws -> (
        saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
        deleteResults: [CKRecord.ID: Result<Void, any Error>]
    ) {
        try await database.modifyRecords(
            saving: records,
            deleting: ids,
            savePolicy: savePolicy,
            atomically: atomically
        )
    }

    @concurrent
    func deleteRecord(withID id: CKRecord.ID) async throws -> CKRecord.ID {
        try await database.deleteRecord(withID: id)
    }
}
