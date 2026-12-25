//
//  StoreHistoryCheck.swift
//  OpenHikes
//
//  Whether anything saved or deleted these rows since the last check, read off
//  the main actor from the Hikes store's persistent history.
//
//  **No query may return a transaction of the device-local store**, even one
//  this file would drop. SwiftData traps as it builds one that wrote a
//  composite column, and that store's models have two. So a check with no
//  token asks only for what CloudKit's import committed, which never writes
//  that store, and later checks read on from the Hikes store's token.
//
//  A check with no token misses the app's own saves, which its callers hear
//  from the main context.
//
//  Measured on iOS 18.6 and 27:
//  - `updatedAttributes` cannot say whether the line was written, so the
//    answer is by row, and the caller compares the line.
//  - A query cannot name its store, and `fetchLimit` counts for each store.
//  - Tokens do not order in memory, so the newest is picked by transaction
//    identifier. The store compares `token >` correctly.
//  - An unchanged line saved again may leave no transaction.
//  - A check takes under a millisecond, however deep the history.
//

import CoreData
import Foundation
import os
import SwiftData

nonisolated enum StoreHistoryCheck {
    private static let logger = Logger(subsystem: "OpenHikes", category: "StoreHistory")

    /// What a check needs, as values: the rows stay where their contexts live.
    struct Request: Sendable {
        let container: ModelContainer
        /// The rows asked about, all in ``storeID``.
        let rows: Set<PersistentIdentifier>
        /// The rows' own store, the one whose transactions are read.
        let storeID: String
        /// When the read of what the caller holds began. A check with no
        /// ``token`` reads every import committed since.
        let since: Date
        /// The newest transaction of the store an earlier check has read.
        let token: DefaultHistoryToken?
    }

    struct Answer: Sendable {
        /// Where the next check starts, or `nil` to start from the read again.
        let token: DefaultHistoryToken?
        /// The rows asked about that a transaction since the last check saved:
        /// every one of them when history could not be read, because none can
        /// be ruled out.
        let savedRows: Set<PersistentIdentifier>
        /// The same of a transaction that deleted them.
        let deletedRows: Set<PersistentIdentifier>
        /// When history was not read, ``savedRows`` and ``deletedRows`` are a
        /// precaution rather than a finding.
        let wasRead: Bool
    }

    /// How a check is made. A seam, so a suite can hold one in flight.
    typealias Making = @concurrent @Sendable (Request) async -> Answer

    /// Reads the store's history since the last check, in a context of its
    /// own.
    @concurrent
    static func answer(_ request: Request) async -> Answer {
        assertOffMainThread("Reading the store's history must stay off the main thread")
        let context = ModelContext(request.container)
        let transactions: [DefaultHistoryTransaction]
        do {
            transactions = try context.fetchHistory(descriptor(for: request))
        } catch {
            // An expired token, say. With no history there is nothing to rule
            // out, and the next check starts from the read again.
            logger.error("Could not read the store's history: \(error.localizedDescription, privacy: .public)")
            return Answer(token: nil, savedRows: request.rows, deletedRows: request.rows, wasRead: false)
        }
        let own = transactions.filter { $0.storeIdentifier == request.storeID }
        let newest = own.max { $0.transactionIdentifier < $1.transactionIdentifier }
        var saved: Set<PersistentIdentifier> = []
        var deleted: Set<PersistentIdentifier> = []
        for change in own.flatMap(\.changes) where request.rows.contains(change.changedPersistentIdentifier) {
            switch change {
            case .update: saved.insert(change.changedPersistentIdentifier)
            case .delete: deleted.insert(change.changedPersistentIdentifier)
            default: break
            }
        }
        return Answer(token: newest?.token ?? request.token, savedRows: saved, deletedRows: deleted, wasRead: true)
    }

    /// The store a `.NSPersistentStoreRemoteChange` is for, read on whatever
    /// thread posted it, so that a save of the other store is dropped there.
    static func storeID(of notification: Notification) -> String? {
        let value = notification.userInfo?[NSStoreUUIDKey]
        return (value as? String) ?? (value as? UUID)?.uuidString
    }

    /// The author CloudKit's mirroring gives the transactions it imports. If
    /// it ever changes, a check with no token finds nothing, and a line
    /// received from another device is missed without a trap.
    private static let importAuthor = "NSCloudKitMirroringDelegate.import"

    private static func descriptor(for request: Request) -> HistoryDescriptor<DefaultHistoryTransaction> {
        if let token = request.token {
            return HistoryDescriptor(predicate: #Predicate { $0.token > token })
        }
        // Never by time alone, which reads the device-local store too.
        let since = request.since
        let importer = importAuthor
        return HistoryDescriptor(predicate: #Predicate { $0.timestamp >= since && $0.author == importer })
    }
}
