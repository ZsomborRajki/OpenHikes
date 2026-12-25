//
//  CloudKitHikeLinkTransportTests.swift
//  OpenHikesTests
//
//  Account checks and save conflicts, without reaching CloudKit.
//

import CloudKit
@testable import OpenHikes
import Testing

@Suite("Saving a link to CloudKit")
struct CloudKitHikeLinkTransportTests {
    @Test("only no account, or a restricted one, is the hiker's to sign in to")
    func accountStatuses() async {
        #expect(await failure(for: .success(.available)) == nil)
        #expect(await failure(for: .success(.noAccount)) == .notSignedIn)
        #expect(await failure(for: .success(.restricted)) == .notSignedIn)
        #expect(await failure(for: .success(.temporarilyUnavailable)) == .unavailable)
        #expect(await failure(for: .success(.couldNotDetermine)) == .unavailable)
    }

    @Test("an account that cannot be asked for is iCloud out of reach")
    func accountOutOfReach() async {
        #expect(await failure(for: .failure(CKError(.networkUnavailable))) == .unreachable)
    }

    @Test("a partial failure confirms only the link whose name was taken")
    func conflictNamesTheLink() {
        let saved = CKRecord.ID(recordName: "saved")
        let other = CKRecord.ID(recordName: "other")
        let error = CKError.partialFailure([saved: CKError(.serverRecordChanged)])
        #expect(CKError.isAlreadySaved(error, recordID: saved))
        #expect(!CKError.isAlreadySaved(error, recordID: other))
        #expect(!CKError.isAlreadySaved(HikeLinkFailure.unreachable, recordID: saved))
    }

    /// What the check throws for one answer.
    private func failure(for account: Result<CKAccountStatus, CKError>) async -> HikeLinkFailure? {
        let transport = CloudKitHikeLinkTransport(account: ScriptedCommunityDatabase(account: account))
        do throws(HikeLinkFailure) {
            try await transport.checkAccount()
            return nil
        } catch {
            return error
        }
    }
}
