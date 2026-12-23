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
    func accountStatuses() {
        #expect(failure(for: .available) == nil)
        #expect(failure(for: .noAccount) == .notSignedIn)
        #expect(failure(for: .restricted) == .notSignedIn)
        #expect(failure(for: .temporarilyUnavailable) == .unavailable)
        #expect(failure(for: .couldNotDetermine) == .unavailable)
    }

    private func failure(for status: CKAccountStatus) -> HikeLinkFailure? {
        status.refusal.map { CloudKitHikeLinkTransport.failure(from: $0, while: "asking for the account") }
    }
}
