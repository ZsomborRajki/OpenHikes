//
//  CloudKitHikeLinkTransportTests.swift
//  OpenHikesTests
//
//  What an iCloud account status means for saving a link. Nothing here
//  reaches CloudKit.
//

import CloudKit
@testable import OpenHikes
import Testing

@Suite("A link's account check")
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
