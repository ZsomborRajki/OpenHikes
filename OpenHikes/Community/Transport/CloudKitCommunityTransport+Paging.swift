//
//  CloudKitCommunityTransport+Paging.swift
//  OpenHikes
//
//  How every query of the public database is paged: the first page or the
//  next one, and, where blocked authors are removed after the server counted
//  them, as many pages as ``CommunityPageBudget`` allows.
//
//  Written once because it was written three times, and the copies had
//  drifted. Browsing logged a record it could not read while the contributed
//  photographs dropped one without a word, neither looked for cancellation
//  between pages, and the review queue spelled the choice between the first
//  page and the next on its own. All three now go through the two functions
//  here, over ``CommunityReviewDatabase``, which is what lets a suite script
//  the pages (`CommunityBudgetedQueryTests`) rather than assert the rule on
//  the budget alone.
//
//  One type with `CloudKitCommunityTransport.swift`, split for length.
//

import CloudKit
import Foundation
import os

nonisolated extension CloudKitCommunityTransport {
    /// One round trip: the first page of `query`, or the page after `cursor`.
    ///
    /// Looks for cancellation before it asks, so a request nobody is waiting
    /// for any more spends no further share of the public database's quota,
    /// which every hiker using the app shares, and again once the answer is
    /// in: a task cancelled while the query was on the wire would otherwise
    /// hand its page to a caller that goes on to fetch what the page names.
    ///
    /// CloudKit's own word for a cancelled request,
    /// `CKError.operationCancelled`, is thrown as `CancellationError`, so no
    /// caller reads a cancellation as the database failing. See
    /// ``isCancellation(_:)``.
    static func page<Database: CommunityReviewDatabase>(
        of query: CKQuery,
        after cursor: Database.Cursor?,
        resultsLimit: Int,
        in database: Database
    ) async throws -> Database.Page {
        try Task.checkCancellation()
        let answer: Database.Page
        do {
            answer = if let cursor {
                try await database.records(continuingMatchFrom: cursor, resultsLimit: resultsLimit)
            } else {
                try await database.records(matching: query, resultsLimit: resultsLimit)
            }
        } catch where isCancellation(error) {
            throw CancellationError()
        }
        try Task.checkCancellation()
        return answer
    }

    /// Whether `error` says the request was cancelled rather than refused or
    /// failed: Swift's `CancellationError`, or CloudKit's
    /// `CKError.operationCancelled`, which is what a request stopped on the
    /// wire throws.
    ///
    /// Asked before an error is mapped to a ``CommunityFailure``, because a
    /// cancellation mapped to `.unavailable` is one a caller cannot tell from
    /// a failure, and the review queue keeps what it found before a later
    /// page's failure as if the queue ended there.
    static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? CKError)?.code == .operationCancelled
    }

    /// Runs `query`, following the cursor only as far as blocked rows make
    /// necessary.
    ///
    /// One page when the hiker has blocked nobody, which is the ordinary
    /// case: `limit` is already more rows than a screen shows, and paging to
    /// fill a list nobody scrolls to the end of would spend requests against
    /// a shared quota for nothing. A page eaten by blocked rows buys another,
    /// up to ``CommunityPageBudget/maxRequests``; see that type for why.
    ///
    /// Errors are thrown as the database threw them, cancellation included.
    /// Each caller maps them to a ``CommunityFailure`` with its own reason.
    ///
    /// - Parameters:
    ///   - reason: What the query is for, for the log.
    ///   - decode: The row a record stands for, or `nil` for one that came
    ///     back whole and still cannot be drawn.
    static func collect<Database: CommunityReviewDatabase, Row: CommunityBlockableRow>(
        _ query: CKQuery,
        limit: Int,
        excluding: Set<String>,
        in database: Database,
        reason: String,
        decoding decode: (CKRecord) -> Row?
    ) async throws -> [Row] {
        var budget = CommunityPageBudget<Row>(limit: limit, excluding: excluding)
        var cursor: Database.Cursor?
        var wantsMore = true
        while wantsMore {
            let (matches, next) = try await page(
                of: query,
                after: cursor,
                resultsLimit: limit,
                in: database
            )
            cursor = next
            wantsMore = budget.accept(
                rows(in: matches, reason: reason, decoding: decode),
                hasMore: next != nil
            )
        }
        return budget.results
    }

    /// The rows on one page, with each record that could not be read named in
    /// the log and left out.
    ///
    /// One unreadable row is not a failed query: a record the server could
    /// not hand back costs that row and nothing else, and so does one it
    /// handed back with a field missing. The second is named rather than
    /// counted, because the only way to fix it is to open that record in the
    /// Console, and `authorID`, the newest field and the only one that
    /// renders nothing, is the likeliest one missing.
    private static func rows<Row>(
        in matches: [(CKRecord.ID, Result<CKRecord, any Error>)],
        reason: String,
        decoding decode: (CKRecord) -> Row?
    ) -> [Row] {
        matches.compactMap { id, result -> Row? in
            switch result {
            case .success(let record):
                guard let row = decode(record) else {
                    logger.error(
                        """
                        Dropped record \(id.recordName, privacy: .public) during \
                        \(reason, privacy: .public): a required field is missing.
                        """
                    )
                    return nil
                }
                return row
            case .failure(let error):
                logger.error(
                    """
                    Skipped a record during \(reason, privacy: .public): \
                    \(error.localizedDescription, privacy: .public)
                    """
                )
                return nil
            }
        }
    }
}
