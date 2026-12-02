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
        #expect(CloudKitHikeLinkTransport.failure(for: .available) == nil)
        #expect(CloudKitHikeLinkTransport.failure(for: .noAccount) == .notSignedIn)
        #expect(CloudKitHikeLinkTransport.failure(for: .restricted) == .notSignedIn)
        #expect(CloudKitHikeLinkTransport.failure(for: .temporarilyUnavailable) == .unavailable)
        #expect(CloudKitHikeLinkTransport.failure(for: .couldNotDetermine) == .unavailable)
    }
}
