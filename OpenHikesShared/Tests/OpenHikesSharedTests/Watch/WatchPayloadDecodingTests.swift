//
//  WatchPayloadDecodingTests.swift
//  OpenHikesSharedTests
//

import Foundation
import OpenHikesShared
import Testing

@Suite("Watch stored files")
struct WatchPayloadDecodingTests {
    @Test("The library and the trail read back exactly as they were written")
    func currentFormatRoundTrips() throws {
        let digest = WatchLibraryDigest(hikes: [WatchTrailFixture.rinnkendlsteigRow], sentAt: WatchTrailFixture.epoch)
        #expect(try WatchLibraryDigest.decodeCurrentFormat(from: JSONEncoder().encode(digest)) == digest)

        let package = WatchTrailFixture.rinnkendlsteig
        #expect(try WatchTrailPackage.decodeCurrentFormat(from: JSONEncoder().encode(package)) == package)
    }

    @Test("A library in an older or newer format is refused", arguments: [-1, 1, 998])
    func libraryInAnotherFormatIsRefused(offset: Int) throws {
        let supported = WatchLibraryDigest.currentSchemaVersion
        let data = try Fixture.rewritten(
            WatchLibraryDigest(hikes: [WatchTrailFixture.rinnkendlsteigRow], sentAt: WatchTrailFixture.epoch),
            toVersion: supported + offset
        )
        #expect(throws: SharedPayloadReadFailure.unsupportedVersion(found: supported + offset, supported: supported)) {
            try WatchLibraryDigest.decodeCurrentFormat(from: data)
        }
    }

    @Test("A trail in an older or newer format is refused", arguments: [-1, 1, 998])
    func trailInAnotherFormatIsRefused(offset: Int) throws {
        let supported = WatchTrailPackage.currentSchemaVersion
        let data = try Fixture.rewritten(WatchTrailFixture.rinnkendlsteig, toVersion: supported + offset)
        #expect(throws: SharedPayloadReadFailure.unsupportedVersion(found: supported + offset, supported: supported)) {
            try WatchTrailPackage.decodeCurrentFormat(from: data)
        }
    }

    @Test("The current format in the wrong shape is refused as malformed")
    func malformedFileIsRefused() throws {
        let data = Data(#"{"schemaVersion":\#(WatchTrailPackage.currentSchemaVersion)}"#.utf8)
        #expect {
            try WatchTrailPackage.decodeCurrentFormat(from: data)
        } throws: { error in
            guard case .malformed = error as? SharedPayloadReadFailure else { return false }
            return true
        }
    }

    private enum Fixture {
        /// Every field intact and only the version changed: the file a build
        /// on the other side of a format change would have left.
        static func rewritten(_ value: some Encodable, toVersion version: Int) throws -> Data {
            let encoded = try JSONEncoder().encode(value)
            var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            object["schemaVersion"] = version
            return try JSONSerialization.data(withJSONObject: object)
        }
    }
}
