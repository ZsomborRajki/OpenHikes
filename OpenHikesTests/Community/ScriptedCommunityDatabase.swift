//
//  ScriptedCommunityDatabase.swift
//  OpenHikesTests
//

import CloudKit
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// A `CommunityDatabase` in memory, because no suite may reach the public
/// database: a record saved there by a test is one every user can see.
///
/// It answers only queries the schema has an index for: every notice, oldest
/// first, listings by `submission`, and contributions by `photoSubmission` or
/// `listing`. Any other is refused with `invalidArguments`, as the
/// server refuses a query on a field with no index, and is recorded as an
/// issue: a query over the submissions would be the security control in
/// ``CommunitySchema`` failing.
///
/// Records keep the order they were added in, which stands for the server's
/// `___createTime`: one made here has no creation date.
///
/// A save is answered as the server is assumed, and was never observed, to
/// answer it: a new record under a taken name is refused with
/// `serverRecordChanged`, and one this handed out is written over the record it
/// came from. No record a suite can make carries a change tag, so which of the
/// two it is goes by whether this handed the object out.
///
/// An edit, which is all that is asked of `modifyRecords`, writes the fields
/// that differ from the copy this handed out, whatever happened to the record
/// since: `.changedKeys`, which compares no change tag. For one that is gone,
/// the server is assumed to answer `unknownItem`.
///
/// A delete takes the named record alone. The server would take a submission's
/// notice with it (`.deleteSelf`).
nonisolated final class ScriptedCommunityDatabase: CommunityDatabase {
    nonisolated struct Cursor: Sendable {
        let query: CKQuery
        let offset: Int
    }

    nonisolated enum Request: Equatable, Sendable {
        /// One page of a query, a continuation included.
        case query(recordType: String, resultsLimit: Int)
        /// One record by its name, whole.
        case open(recordName: String)
        /// Several by their names, whole.
        case download(recordNames: [String])
        /// Several by their names, with these fields alone.
        case fetch(recordNames: [String], desiredKeys: [String])
        case save(recordType: String)
        case modify(
            saving: [String],
            deleting: [String],
            savePolicy: CKModifyRecordsOperation.RecordSavePolicy,
            atomically: Bool
        )
        case delete(recordName: String)
        case accountStatus
    }

    /// What one save carried, copied out of the record while it was in hand.
    nonisolated struct Saved: Equatable, Sendable {
        let recordType: String
        let recordName: String
        /// Each reference field, mapped to the name of the record it points at.
        let references: [String: String]
        /// The fields that carry an uploaded file.
        let assetFields: Set<String>

        init(_ record: CKRecord) {
            let fields = record.allKeys()
            recordType = record.recordType
            recordName = record.recordID.recordName
            references = Dictionary(uniqueKeysWithValues: fields.compactMap { field in
                (record[field] as? CKRecord.Reference).map { (field, $0.recordID.recordName) }
            })
            assetFields = Set(fields.filter { record[$0] is CKAsset || record[$0] is [CKAsset] })
        }
    }

    /// A copy a fetch or a save has returned, which is what would carry a
    /// change tag, and the fields it had then.
    nonisolated private struct HandedOut {
        let record: CKRecord
        let fields: [String: NSObject]

        init(_ record: CKRecord) {
            self.record = record
            fields = Dictionary(uniqueKeysWithValues: record.allKeys().compactMap { key in
                (record[key] as? NSObject).map { (key, $0) }
            })
        }

        /// The fields somebody has set or cleared on it since, one it was
        /// handed out without included. The record's own answer counts the
        /// ones it was handed out with as well.
        var changedKeys: [String] {
            record.changedKeys().filter { fields[$0] == nil || fields[$0] != record[$0] as? NSObject }
        }
    }

    nonisolated private struct State {
        var records: [CKRecord]
        var account: Result<CKAccountStatus, CKError>
        var requests: [Request] = []
        var saved: [Saved] = []
        var refusedDeletes: [String: any Error] = [:]
        var refusedQueries: [String: CKError] = [:]
        var refusedSaves: [String: CKError] = [:]
        /// The types whose next save lands and is answered with a failure.
        var lostSaveAnswers: Set<String> = []
        var refusedEdits: (any Error)?
        var handedOut: [HandedOut] = []
        /// By page of the notice query, counted from zero across every look.
        var refusedNoticePages: [Int: CKError] = [:]
        var noticePagesRead = 0
        var refusedFetches: (any Error)?
        /// What a fetch answers about one record: an error, or `nil` to leave
        /// it out.
        var scriptedItems: [String: CKError?] = [:]
        /// What happens to the records once the next fetch has been answered.
        var afterNextFetch: (@Sendable (inout [CKRecord]) -> Void)?
        /// Cancels the task that asked, and still answers: a reviewer who left
        /// while the request was on the wire.
        var cancelsOnNoticeQuery = false

        func record(_ id: CKRecord.ID) -> CKRecord? {
            records.first { $0.recordID == id }
        }

        /// A copy to answer with, of the fields that were asked for. It starts
        /// from no field at all, because one taken off a copy would count as
        /// changed.
        mutating func handOut(
            _ record: CKRecord,
            fields isWanted: (CKRecord.FieldKey) -> Bool = { _ in true }
        ) throws -> CKRecord {
            let archiver = NSKeyedArchiver(requiringSecureCoding: true)
            record.encodeSystemFields(with: archiver)
            let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
            let copy = try #require(CKRecord(coder: unarchiver))
            for key in record.allKeys() where isWanted(key) { copy[key] = record[key] }
            handedOut.append(HandedOut(copy))
            return copy
        }

        /// What a fetch by name says about each record. One it leaves out has
        /// no entry.
        mutating func answer(
            _ ids: [CKRecord.ID],
            fields isWanted: (CKRecord.FieldKey) -> Bool = { _ in true }
        ) throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
            if let refusedFetches { throw refusedFetches }
            var found: [CKRecord.ID: Result<CKRecord, any Error>] = [:]
            for id in ids {
                if let scripted = scriptedItems[id.recordName] {
                    found[id] = scripted.map { .failure($0) }
                } else if let record = record(id) {
                    found[id] = .success(try handOut(record, fields: isWanted))
                } else {
                    found[id] = .failure(CKError(.unknownItem))
                }
            }
            afterNextFetch?(&records)
            afterNextFetch = nil
            return found
        }
    }

    private let state: Mutex<State>

    /// - Parameter account: What the account check answers, or fails with.
    init(records: [CKRecord] = [], account: Result<CKAccountStatus, CKError> = .success(.available)) {
        state = Mutex(State(records: records, account: account))
    }

    /// The real transport, over this.
    var transport: CloudKitCommunityTransport { CloudKitCommunityTransport(database: self) }

    /// Adds records that are newer than any already here.
    func insert(_ records: [CKRecord]) {
        state.withLock { $0.records += records }
    }

    func refuseDeletes(of recordNames: [String], with error: any Error) {
        state.withLock { held in
            for name in recordNames { held.refusedDeletes[name] = error }
        }
    }

    func refuseQueries(of recordType: String, with error: CKError) {
        state.withLock { $0.refusedQueries[recordType] = error }
    }

    /// An edit of one is answered with `error` as that record's result.
    func refuseSaves(of recordType: String, with error: CKError) {
        state.withLock { $0.refusedSaves[recordType] = error }
    }

    /// The whole request fails, and not only a record in it.
    func refuseEdits(with error: any Error) {
        state.withLock { $0.refusedEdits = error }
    }

    /// What somebody else does between the next fetch and whatever follows it.
    func afterNextFetch(_ change: @escaping @Sendable (inout [CKRecord]) -> Void) {
        state.withLock { $0.afterNextFetch = change }
    }

    /// The save lands, and the caller is told that the connection dropped.
    func loseAnswer(toNextSaveOf recordType: String) {
        state.withLock { _ = $0.lostSaveAnswers.insert(recordType) }
    }

    /// `page` counts from the next one, which is zero.
    func refuseNoticePage(_ page: Int, with error: CKError) {
        state.withLock { $0.refusedNoticePages[$0.noticePagesRead + page] = error }
    }

    func refuseFetches(with error: any Error) {
        state.withLock { $0.refusedFetches = error }
    }

    /// The fetch itself succeeds, with `error` as this record's result.
    func refuseFetch(of recordName: String, with error: CKError) {
        state.withLock { _ = $0.scriptedItems.updateValue(error, forKey: recordName) }
    }

    func leaveOut(_ recordName: String) {
        state.withLock { _ = $0.scriptedItems.updateValue(nil, forKey: recordName) }
    }

    func cancelDuringNoticeQueries() {
        state.withLock { $0.cancelsOnNoticeQuery = true }
    }

    /// Every request so far, refused ones included.
    var requests: [Request] {
        state.withLock { $0.requests }
    }

    /// Every new record or rewritten one that `save` was asked for, in order,
    /// refused ones included.
    var saved: [Saved] {
        state.withLock { $0.saved }
    }

    /// The names a delete was asked for, in order, refused ones included.
    var deletions: [String] {
        requests.compactMap { request in
            guard case .delete(let recordName) = request else { return nil }
            return recordName
        }
    }

    func contains(_ recordName: String) -> Bool {
        state.withLock { held in held.records.contains { $0.recordID.recordName == recordName } }
    }

    /// Oldest first.
    func recordNames(of recordType: String) -> [String] {
        state.withLock { held in
            held.records.filter { $0.recordType == recordType }.map(\.recordID.recordName)
        }
    }

    func record(named recordName: String) -> CKRecord? {
        state.withLock { held in
            held.records.first { $0.recordID.recordName == recordName }?.copy() as? CKRecord
        }
    }

    func forgetRequests() {
        state.withLock { $0.requests = [] }
    }

    @concurrent
    func accountStatus() async throws -> CKAccountStatus {
        try state.withLock { held in
            held.requests.append(.accountStatus)
            return try held.account.get()
        }
    }

    @concurrent
    func records(matching query: CKQuery, resultsLimit: Int) async throws -> Page {
        try page(of: Cursor(query: query, offset: 0), resultsLimit: resultsLimit)
    }

    @concurrent
    func records(continuingMatchFrom cursor: Cursor, resultsLimit: Int) async throws -> Page {
        try page(of: cursor, resultsLimit: resultsLimit)
    }

    @concurrent
    func record(for id: CKRecord.ID) async throws -> CKRecord {
        try state.withLock { held in
            held.requests.append(.open(recordName: id.recordName))
            let answer = try held.answer([id])[id]
            return try #require(answer, "a record asked for by itself is answered for").get()
        }
    }

    @concurrent
    func records(for ids: [CKRecord.ID]) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        try state.withLock { held in
            held.requests.append(.download(recordNames: ids.map(\.recordName)))
            return try held.answer(ids)
        }
    }

    @concurrent
    func records(
        for ids: [CKRecord.ID],
        desiredKeys: [CKRecord.FieldKey]
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        try state.withLock { held in
            held.requests.append(.fetch(recordNames: ids.map(\.recordName), desiredKeys: desiredKeys))
            return try held.answer(ids, fields: desiredKeys.contains)
        }
    }

    @concurrent
    func save(_ record: CKRecord) async throws -> CKRecord {
        try state.withLock { held in
            held.requests.append(.save(recordType: record.recordType))
            held.saved.append(Saved(record))
            if let refusal = held.refusedSaves[record.recordType] { throw refusal }
            let stored: CKRecord
            if let existing = held.record(record.recordID) {
                guard held.handedOut.contains(where: { $0.record === record }) else {
                    throw CKError(.serverRecordChanged)
                }
                for key in record.allKeys() { existing[key] = record[key] }
                stored = existing
            } else {
                stored = try #require(record.copy() as? CKRecord)
                held.records.append(stored)
            }
            if held.lostSaveAnswers.remove(record.recordType) != nil { throw CKError(.networkFailure) }
            return try held.handOut(stored)
        }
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
        try state.withLock { held in
            held.requests.append(.modify(
                saving: records.map(\.recordID.recordName),
                deleting: ids.map(\.recordName),
                savePolicy: savePolicy,
                atomically: atomically
            ))
            if let refusal = held.refusedEdits { throw refusal }
            var answers: [CKRecord.ID: Result<CKRecord, any Error>] = [:]
            for record in records {
                if let refusal = held.refusedSaves[record.recordType] {
                    answers[record.recordID] = .failure(refusal)
                } else if let existing = held.record(record.recordID) {
                    let fetched = try #require(held.handedOut.last { $0.record === record })
                    for key in fetched.changedKeys { existing[key] = record[key] }
                    answers[record.recordID] = .success(try held.handOut(existing))
                } else {
                    answers[record.recordID] = .failure(CKError(.unknownItem))
                }
            }
            return (answers, [:])
        }
    }

    @concurrent
    func deleteRecord(withID id: CKRecord.ID) async throws -> CKRecord.ID {
        try state.withLock { held in
            held.requests.append(.delete(recordName: id.recordName))
            if let refusal = held.refusedDeletes[id.recordName] { throw refusal }
            guard held.records.contains(where: { $0.recordID == id }) else { throw CKError(.unknownItem) }
            held.records.removeAll { $0.recordID == id }
            return id
        }
    }

    private func page(of cursor: Cursor, resultsLimit: Int) throws -> Page {
        try state.withLock { held in
            let query = cursor.query
            held.requests.append(.query(recordType: query.recordType, resultsLimit: resultsLimit))
            if query.recordType == CommunitySchema.noticeType {
                let page = held.noticePagesRead
                held.noticePagesRead += 1
                if let refusal = held.refusedNoticePages[page] { throw refusal }
                if held.cancelsOnNoticeQuery { withUnsafeCurrentTask { $0?.cancel() } }
            }
            if let refusal = held.refusedQueries[query.recordType] { throw refusal }
            guard let matches = Self.matcher(for: query) else {
                Issue.record("The transport ran a query the schema has no index for: \(query)")
                throw CKError(.invalidArguments)
            }
            let answer = held.records.filter(matches)
            let page = answer.dropFirst(cursor.offset).prefix(resultsLimit)
            let end = cursor.offset + page.count
            return (
                matchResults: page.map { ($0.recordID, .success($0)) },
                queryCursor: end < answer.count ? Cursor(query: query, offset: end) : nil
            )
        }
    }
}

// MARK: - The queries with an index

nonisolated extension ScriptedCommunityDatabase {
    /// `nil` for a query the public database would refuse.
    private static func matcher(for query: CKQuery) -> ((CKRecord) -> Bool)? {
        let recordType = query.recordType
        let isOfType: (CKRecord) -> Bool = { $0.recordType == recordType }
        switch recordType {
        case CommunitySchema.noticeType:
            return query.predicate.predicateFormat == "TRUEPREDICATE" ? isOfType : nil
        case CommunitySchema.listingType:
            return referenceMatcher(for: query, field: CommunitySchema.Listing.submission, isOfType)
        case CommunitySchema.contributionType:
            return referenceMatcher(for: query, field: CommunitySchema.Contribution.photoSubmission, isOfType)
                ?? targetMatcher(for: query, isOfType)
        default:
            return nil
        }
    }

    /// A published record by the submission it names: one of several, as the
    /// queue asks, or one alone, as an author's device does.
    private static func referenceMatcher(
        for query: CKQuery,
        field: String,
        _ isOfType: @escaping (CKRecord) -> Bool
    ) -> ((CKRecord) -> Bool)? {
        guard let comparison = query.predicate as? NSComparisonPredicate,
              comparison.leftExpression.keyPath == field
        else { return nil }
        let asked = comparison.rightExpression.constantValue
        let wanted: Set<CKRecord.ID>
        if comparison.predicateOperatorType == .in, let references = asked as? [CKRecord.Reference] {
            wanted = Set(references.map(\.recordID))
        } else if comparison.predicateOperatorType == .equalTo, let reference = asked as? CKRecord.Reference {
            wanted = [reference.recordID]
        } else {
            return nil
        }
        return { record in
            guard isOfType(record), let reference = record[field] as? CKRecord.Reference else { return false }
            return wanted.contains(reference.recordID)
        }
    }

    /// The contributions published onto one hike.
    private static func targetMatcher(
        for query: CKQuery,
        _ isOfType: @escaping (CKRecord) -> Bool
    ) -> ((CKRecord) -> Bool)? {
        let field = CommunitySchema.Contribution.listing
        guard let comparison = query.predicate as? NSComparisonPredicate,
              comparison.predicateOperatorType == .equalTo,
              comparison.leftExpression.keyPath == field,
              let listingID = comparison.rightExpression.constantValue as? String
        else { return nil }
        return { isOfType($0) && $0[field] as? String == listingID }
    }
}
