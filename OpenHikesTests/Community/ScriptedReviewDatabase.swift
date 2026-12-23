//
//  ScriptedReviewDatabase.swift
//  OpenHikesTests
//

import CloudKit
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// A `CommunityReviewDatabase` in memory, because no suite may reach the public
/// database: a record saved there by a test is one every user can see.
///
/// It answers only the queries the schema has an index for: every notice,
/// oldest first, listings by `submission`, and contributions by
/// `photoSubmission`. Any other is refused with `invalidArguments`, as the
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
/// A delete takes the named record alone. The server would take a submission's
/// notice with it (`.deleteSelf`).
nonisolated final class ScriptedReviewDatabase: CommunityReviewDatabase {
    nonisolated struct Cursor: Sendable {
        let query: CKQuery
        let offset: Int
    }

    nonisolated enum Request: Equatable, Sendable {
        /// One page of a query, a continuation included.
        case query(recordType: String, resultsLimit: Int)
        case fetch(recordNames: [String])
        case save(recordType: String)
        case delete(recordName: String)
    }

    nonisolated private struct State {
        var records: [CKRecord]
        var requests: [Request] = []
        var refusedDeletes: [String: CKError] = [:]
        var refusedQueries: [String: CKError] = [:]
        var refusedSaves: [String: CKError] = [:]
        /// The types whose next save lands and is answered with a failure.
        var lostSaveAnswers: Set<String> = []
        /// Every copy a fetch or a save has returned: the ones that would carry
        /// a change tag.
        var handedOut: [CKRecord] = []
        /// By page of the notice query, counted from zero across every look.
        var refusedNoticePages: [Int: CKError] = [:]
        var noticePagesRead = 0
        var refusedFetches: (any Error)?
        /// What a fetch answers about one record: an error, or `nil` to leave
        /// it out.
        var scriptedItems: [String: CKError?] = [:]
        /// Cancels the task that asked, and still answers: a reviewer who left
        /// while the request was on the wire.
        var cancelsOnNoticeQuery = false
    }

    private let state: Mutex<State>

    init(records: [CKRecord] = []) {
        state = Mutex(State(records: records))
    }

    /// Adds records that are newer than any already here.
    func insert(_ records: [CKRecord]) {
        state.withLock { $0.records += records }
    }

    func refuseDeletes(of recordNames: [String], with error: CKError) {
        state.withLock { held in
            for name in recordNames { held.refusedDeletes[name] = error }
        }
    }

    func refuseQueries(of recordType: String, with error: CKError) {
        state.withLock { $0.refusedQueries[recordType] = error }
    }

    func refuseSaves(of recordType: String, with error: CKError) {
        state.withLock { $0.refusedSaves[recordType] = error }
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
    func records(matching query: CKQuery, resultsLimit: Int) async throws -> Page {
        try page(of: Cursor(query: query, offset: 0), resultsLimit: resultsLimit)
    }

    @concurrent
    func records(continuingMatchFrom cursor: Cursor, resultsLimit: Int) async throws -> Page {
        try page(of: cursor, resultsLimit: resultsLimit)
    }

    @concurrent
    func records(
        for ids: [CKRecord.ID],
        desiredKeys: [CKRecord.FieldKey]
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        try state.withLock { held in
            held.requests.append(.fetch(recordNames: ids.map(\.recordName)))
            if let refusal = held.refusedFetches { throw refusal }
            var found: [CKRecord.ID: Result<CKRecord, any Error>] = [:]
            for id in ids {
                if let scripted = held.scriptedItems[id.recordName] {
                    found[id] = scripted.map { .failure($0) }
                } else if let record = held.records.first(where: { $0.recordID == id })?.copy() as? CKRecord {
                    for key in record.allKeys() where !desiredKeys.contains(key) { record[key] = nil }
                    held.handedOut.append(record)
                    found[id] = .success(record)
                } else {
                    found[id] = .failure(CKError(.unknownItem))
                }
            }
            return found
        }
    }

    @concurrent
    func save(_ record: CKRecord) async throws -> CKRecord {
        try state.withLock { held in
            held.requests.append(.save(recordType: record.recordType))
            if let refusal = held.refusedSaves[record.recordType] { throw refusal }
            let stored: CKRecord
            if let existing = held.records.first(where: { $0.recordID == record.recordID }) {
                guard held.handedOut.contains(where: { $0 === record }) else {
                    throw CKError(.serverRecordChanged)
                }
                for key in record.allKeys() { existing[key] = record[key] }
                stored = existing
            } else {
                stored = try #require(record.copy() as? CKRecord)
                held.records.append(stored)
            }
            if held.lostSaveAnswers.remove(record.recordType) != nil { throw CKError(.networkFailure) }
            let answer = try #require(stored.copy() as? CKRecord)
            held.handedOut.append(answer)
            return answer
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
                Issue.record("The review queue ran a query the schema has no index for: \(query)")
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
        default:
            return nil
        }
    }

    /// The one predicate the queue asks of a published type.
    private static func referenceMatcher(
        for query: CKQuery,
        field: String,
        _ isOfType: @escaping (CKRecord) -> Bool
    ) -> ((CKRecord) -> Bool)? {
        guard let comparison = query.predicate as? NSComparisonPredicate,
              comparison.predicateOperatorType == .in,
              comparison.leftExpression.keyPath == field,
              let references = comparison.rightExpression.constantValue as? [CKRecord.Reference]
        else { return nil }
        let wanted = Set(references.map(\.recordID))
        return { record in
            guard isOfType(record), let reference = record[field] as? CKRecord.Reference else { return false }
            return wanted.contains(reference.recordID)
        }
    }
}

/// What an upload or a publication leaves behind, as the transport builds it.
enum ReviewQueueFixture {
    static func noticeName(for submissionID: String) -> String {
        CommunitySchema.Notice.recordName(forSubmission: submissionID)
    }

    /// A hike submission and the notice queueing it.
    static func hike(_ submissionID: String) -> [CKRecord] {
        let submission = CKRecord(
            recordType: CommunitySchema.submissionType,
            recordID: CKRecord.ID(recordName: submissionID)
        )
        submission[CommunitySchema.Submission.title] = submissionID
        submission[CommunitySchema.Submission.authorName] = "Anna"
        return [submission, notice(for: submissionID, through: CommunitySchema.Notice.submission)]
    }

    /// A photo submission aimed at `listingID`, and the notice queueing it.
    static func photos(_ submissionID: String, onto listingID: String = "listing-1") -> [CKRecord] {
        let submission = CKRecord(
            recordType: CommunitySchema.photoSubmissionType,
            recordID: CKRecord.ID(recordName: submissionID)
        )
        submission[CommunitySchema.PhotoSubmission.listing] = listingID
        submission[CommunitySchema.PhotoSubmission.authorName] = "Aino"
        return [submission, notice(for: submissionID, through: CommunitySchema.Notice.photoSubmission)]
    }

    static func listing(publishing submissionID: String) -> CKRecord {
        let listing = CKRecord(recordType: CommunitySchema.listingType)
        listing[CommunitySchema.Listing.submission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: submissionID),
            action: .none
        )
        listing[CommunitySchema.Listing.authorID] = "author-\(submissionID)"
        return listing
    }

    static func contribution(publishing photoSubmissionID: String) -> CKRecord {
        let contribution = CKRecord(recordType: CommunitySchema.contributionType)
        contribution[CommunitySchema.Contribution.photoSubmission] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: photoSubmissionID),
            action: .none
        )
        contribution[CommunitySchema.Contribution.authorID] = "author-\(photoSubmissionID)"
        return contribution
    }

    /// `row` as the server hands it over. CloudKit stamps the author on a real
    /// submission and no record made on a device can carry one, and a
    /// publication without one comes back unreadable, by design.
    static func stamped(_ row: CommunityPendingSubmission) -> CommunityPendingSubmission {
        var row = row
        row.authorID = "author-\(row.submissionID)"
        return row
    }

    static func stamped(_ row: CommunityPendingPhotos) -> CommunityPendingPhotos {
        var row = row
        row.authorID = "author-\(row.photoSubmissionID)"
        return row
    }

    private static func notice(for submissionID: String, through field: String) -> CKRecord {
        let notice = CKRecord(
            recordType: CommunitySchema.noticeType,
            recordID: CKRecord.ID(recordName: noticeName(for: submissionID))
        )
        notice[field] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: submissionID),
            action: .deleteSelf
        )
        return notice
    }
}
