//
//  CloudKitHikeLinkTransport.swift
//  OpenHikes
//
//  A link's record in the public database: saved by the hiker who shares it,
//  read by openhikes.app's Worker through CloudKit Web Services, and deleted
//  by *Stop Sharing Link*.
//
//  The record type, its one field and its grants are in ``CommunitySchema``,
//  beside the other public types, under *The fourth family*. The short of
//  it: anybody may read one they can name, its creator may delete it, and
//  no field has an index, so nothing lists links.
//
//  The container is built inside each call, for the reason
//  ``CloudKitCommunityTransport`` builds its own: the first
//  `CKContainer(identifier:)` in a process shakes hands with CloudKit's
//  daemon synchronously.
//

import CloudKit
import Foundation
import os

nonisolated struct CloudKitHikeLinkTransport: HikeLinkPublishing {
    static let logger = Logger(subsystem: "OpenHikes", category: "HikeLinks")

    let containerIdentifier: String

    /// How long a save may take before it is given up, so a save that was
    /// sent is either answered or abandoned within this, and the window
    /// ``HikeLinkSharing/settleSeconds`` waits for is a bound rather than a
    /// guess. CloudKit's own default lets an operation run for days.
    static let publishTimeout: TimeInterval = 60

    init(containerIdentifier: String = CloudSyncCoordinator.containerIdentifier) {
        self.containerIdentifier = containerIdentifier
    }

    @concurrent
    func checkAccount() async throws(HikeLinkFailure) {
        let status: CKAccountStatus
        do {
            status = try await CKContainer(identifier: containerIdentifier).accountStatus()
        } catch {
            throw Self.failure(from: error, while: "asking for the account")
        }
        if let failure = Self.failure(for: status) { throw failure }
    }

    /// What `status` keeps a link from being saved for, or `nil` for an
    /// account that may save one. Only no account, or one the device
    /// restricts, is the hiker's to sign in to: an account iCloud cannot
    /// answer for this moment is not a signed-out one.
    static func failure(for status: CKAccountStatus) -> HikeLinkFailure? {
        switch status {
        case .available: nil
        case .noAccount, .restricted: .notSignedIn
        case .couldNotDetermine, .temporarilyUnavailable: .unavailable
        @unknown default: .unavailable
        }
    }

    @concurrent
    func publish(_ document: Data, as linkID: String) async throws(HikeLinkFailure) {
        let container = CKContainer(identifier: containerIdentifier)
        do {
            let record = CKRecord(
                recordType: CommunitySchema.linkType,
                recordID: CKRecord.ID(recordName: linkID)
            )
            // A string field, as the reader asks for it. The document is
            // UTF-8 JSON by construction.
            guard let text = String(bytes: document, encoding: .utf8) else { throw HikeLinkFailure.unavailable }
            record[CommunitySchema.Link.document] = text
            let configuration = CKOperation.Configuration()
            configuration.timeoutIntervalForResource = Self.publishTimeout
            _ = try await container.publicCloudDatabase.configuredWith(configuration: configuration) { database in
                try await database.save(record)
            }
        } catch let failure as HikeLinkFailure {
            throw failure
        } catch {
            // The name is taken, and only this app takes names from this
            // space: an earlier save of the same link landed and its answer
            // did not. Assumed from the error a re-save without a change tag
            // gets, and not yet observed against a container.
            if Self.isAlreadySaved(error, linkID: linkID) { return }
            throw Self.failure(from: error, while: "publishing a link")
        }
    }

    @concurrent
    func exists(_ linkID: String) async throws(HikeLinkFailure) -> Bool {
        let database = CKContainer(identifier: containerIdentifier).publicCloudDatabase
        let recordID = CKRecord.ID(recordName: linkID)
        do {
            // The name and nothing else: whether it is there is the question.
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
        return await HikeLinkBatches.withdraw(linkIDs) { batch throws(HikeLinkBatches.Refusal) in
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
                if (error as? CKError)?.code == .limitExceeded { throw .tooMany }
                throw .failed(Self.failure(from: error, while: "stopping a link"))
            }
        }
    }

    /// Whether `error` says a record under `linkID` already exists.
    static func isAlreadySaved(_ error: any Error, linkID: String) -> Bool {
        guard let ckError = error as? CKError else { return false }
        if ckError.code == .serverRecordChanged { return true }
        guard ckError.code == .partialFailure,
              let inner = ckError.partialErrorsByItemID?[CKRecord.ID(recordName: linkID)] as? CKError
        else { return false }
        return inner.code == .serverRecordChanged
    }

    /// Whether `error` says the record is not there, which a delete wanted.
    static func isGone(_ error: any Error) -> Bool {
        (error as? CKError)?.code == .unknownItem
    }

    /// `error` in the hiker's terms, logged with what was being done.
    static func failure(from error: any Error, while reason: String) -> HikeLinkFailure {
        logger.error(
            "Link request failed while \(reason, privacy: .public): \(error.localizedDescription, privacy: .public)"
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
