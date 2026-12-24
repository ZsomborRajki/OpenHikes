//
//  CloudKitCommunityTransport+Paging.swift
//  OpenHikes
//
//  How every query of the public database is paged, browsing, contributed
//  photographs and the review queue alike. Generic over the database, because
//  a page's cursor is of its type: Swift opens the transport's own when it is
//  passed in.
//

import CloudKit
import Foundation
import os

nonisolated extension CloudKitCommunityTransport {
    /// One round trip: the first page of `query`, or the page after `cursor`.
    ///
    /// Looks for cancellation before it asks, because every hiker shares the
    /// public database's quota, and again once the answer is in, or a cancelled
    /// caller would go on to fetch what the page names.
    ///
    /// `CKError.operationCancelled` is thrown as `CancellationError`, so that
    /// no caller reads a cancellation as the database failing
    /// (``RequestCancellation``).
    static func page<Database: CommunityDatabase>(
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
        } catch where RequestCancellation.covers(error) {
            throw CancellationError()
        }
        try Task.checkCancellation()
        return answer
    }

    /// Runs `query`, following the cursor only as far as blocked rows make
    /// necessary: one page when the hiker has blocked nobody, and otherwise up
    /// to ``CommunityPageBudget/maxRequests``.
    ///
    /// Errors are thrown as the database threw them, and each caller maps them
    /// to a ``CommunityFailure``.
    ///
    /// - Parameters:
    ///   - reason: What the query is for, for the log.
    ///   - decode: The row a record stands for, or `nil` for one that came
    ///     back whole and still cannot be drawn.
    static func collect<Database: CommunityDatabase, Row: CommunityBlockableRow>(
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

    /// The rows on one page. A record that could not be read costs its own row
    /// and nothing else. It is named in the log, because the only way to fix
    /// one is to open it in the Console, but privately: its name says where the
    /// hiker was looking.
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
                        Dropped record \(id.recordName, privacy: .private) during \
                        \(reason, privacy: .public): a required field is missing.
                        """
                    )
                    return nil
                }
                return row
            case .failure(let error):
                logger.error(
                    """
                    Skipped record \(id.recordName, privacy: .private) during \
                    \(reason, privacy: .public): \
                    \(error.publicLogText, privacy: .public)
                    """
                )
                return nil
            }
        }
    }
}
