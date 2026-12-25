//
//  CloudKitHikeLinkTransport.swift
//  OpenHikes
//
//  A link's record in the public database: saved by the hiker who shares it,
//  and read by openhikes.app's Worker. ``CommunitySchema/linkType`` has its
//  grants and why no field is indexed.
//
//  The container is built inside each call: the first
//  `CKContainer(identifier:)` in a process shakes hands with CloudKit's daemon
//  synchronously.
//

import CloudKit
import Foundation
import os

nonisolated struct CloudKitHikeLinkTransport: HikeLinkPublishing {
    static let logger = Logger(subsystem: "OpenHikes", category: "HikeLinks")

    let containerIdentifier: String

    /// What ``checkAccount()`` asks, which a suite scripts. No link is saved
    /// through it.
    private let account: any CommunityDatabase

    /// Keep the request short enough to leave a margin in ``HikeLinkSharing/settleSeconds``.
    /// CloudKit's own default lets an operation run for days.
    static let publishTimeout: TimeInterval = 60

    init(
        containerIdentifier: String = CloudSyncCoordinator.containerIdentifier,
        account: (any CommunityDatabase)? = nil
    ) {
        self.containerIdentifier = containerIdentifier
        self.account = account ?? CloudKitCommunityDatabase(containerIdentifier: containerIdentifier)
    }

    @concurrent
    func checkAccount() async throws(HikeLinkFailure) {
        do {
            if let refusal = try await account.accountStatus().refusal { throw refusal }
        } catch {
            throw Self.failure(from: error, while: "asking for the account")
        }
    }

    @concurrent
    func publish(_ document: Data, as linkID: String) async throws(HikeLinkFailure) {
        let container = CKContainer(identifier: containerIdentifier)
        let recordID = CKRecord.ID(recordName: linkID)
        do {
            let record = CKRecord(recordType: CommunitySchema.linkType, recordID: recordID)
            // A string field, as the reader asks for it.
            guard let text = String(bytes: document, encoding: .utf8) else { throw HikeLinkFailure.unavailable }
            record[CommunitySchema.Link.document] = text
            let configuration = CKOperation.Configuration()
            configuration.timeoutIntervalForResource = Self.publishTimeout
            _ = try await container.publicCloudDatabase.configuredWith(configuration: configuration) { database in
                try await database.save(record)
            }
        } catch let failure as HikeLinkFailure {
            throw failure
        } catch where CKError.isAlreadySaved(error, recordID: recordID) {
            return
        } catch {
            throw Self.failure(from: error, while: "publishing a link")
        }
    }

    @concurrent
    func exists(_ linkID: String) async throws(HikeLinkFailure) -> Bool {
        let database = CKContainer(identifier: containerIdentifier).publicCloudDatabase
        let recordID = CKRecord.ID(recordName: linkID)
        do {
            let results = try await database.records(for: [recordID], desiredKeys: [])
            switch results[recordID] {
            case .success: return true
            case nil: return false
            case .failure(let error) where Self.isGone(error): return false
            case .failure(let error): throw error
            }
        } catch {
            if Self.isGone(error) { return false }
            throw Self.failure(from: error, while: "checking a link")
        }
    }

    @concurrent
    func withdraw(_ linkIDs: [String]) async -> HikeLinkWithdrawal {
        let database = CKContainer(identifier: containerIdentifier).publicCloudDatabase
        return await HikeLinkBatches.withdraw(linkIDs) { batch in
            do {
                let (_, deletions) = try await database.modifyRecords(
                    saving: [],
                    deleting: batch.map { CKRecord.ID(recordName: $0) }
                )
                var done = HikeLinkWithdrawal()
                for (recordID, result) in deletions {
                    switch result {
                    case .success:
                        done.gone.insert(recordID.recordName)
                    case .failure(let error) where Self.isGone(error):
                        done.gone.insert(recordID.recordName)
                    case .failure(let error):
                        done.failure = done.failure ?? Self.failure(from: error, while: "stopping a link")
                    }
                }
                return done
            } catch {
                return HikeLinkWithdrawal(failure: Self.failure(from: error, while: "stopping a link"))
            }
        }
    }

    /// Whether `error` says the record is not there, which a delete wanted.
    static func isGone(_ error: any Error) -> Bool {
        (error as? CKError)?.code == .unknownItem
    }

    /// `error` in the hiker's terms, logged with what was being done. The
    /// sentence is private because it can name the link, which opens the hike
    /// for anybody.
    static func failure(from error: any Error, while reason: String) -> HikeLinkFailure {
        logger.error(
            """
            Link request failed while \(reason, privacy: .public): \
            \(error.publicLogText, privacy: .public). \(error.localizedDescription, privacy: .private)
            """
        )
        guard let ckError = error as? CKError else { return .unavailable }
        switch ckError.code {
        case .networkFailure, .networkUnavailable, .requestRateLimited, .serviceUnavailable, .zoneBusy:
            return .unreachable
        case .notAuthenticated, .managedAccountRestricted:
            return .notSignedIn
        default:
            return .unavailable
        }
    }
}
