//
//  WatchLinkTests.swift
//  OpenHikesSharedTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Watch link envelope")
struct WatchLinkTests {
    @Test("Every kind round-trips through its own pair of functions")
    func everyKindRoundTrips() throws {
        let digest = WatchLibraryDigest(hikes: [WatchTrailFixture.rinnkendlsteigRow])
        #expect(try WatchLink.libraryDigest(from: WatchLink.message(digest)) == digest)

        let request = WatchTrailRequest(hikeID: Fixture.hikeID)
        #expect(try WatchLink.trailRequest(from: WatchLink.message(request)) == request)

        let package = WatchTrailFixture.rinnkendlsteig
        #expect(try WatchLink.trailPackage(from: WatchLink.message(package)) == package)
        #expect(try WatchLink.sentTrail(from: WatchLink.message(sentTrail: package)) == package)

        let keep = WatchSentTrailRequest(hikeIDs: [Fixture.hikeID], librarySentAt: Date(timeIntervalSince1970: 1000))
        #expect(try WatchLink.sentTrailRequest(from: WatchLink.message(keep)) == keep)

        let receipt = WatchWalkReceipt(sessionID: Fixture.sessionID)
        #expect(try WatchLink.walkReceipt(from: WatchLink.message(receipt)) == receipt)
    }

    @Test("A library that says nothing of Auto-Pause, as a phone a build behind sends, leaves it on")
    func libraryWithoutTheSwitchLeavesAutoPauseOn() throws {
        let silent = try WatchLink.libraryDigest(from: WatchLink.message(WatchLibraryDigest(hikes: [])))
        #expect(silent.autoPauseEnabled == nil)
        #expect(silent.isAutoPauseOn)

        let off = WatchLibraryDigest(hikes: [], autoPauseEnabled: false)
        #expect(try !WatchLink.libraryDigest(from: WatchLink.message(off)).isAutoPauseOn)
    }

    @Test("A message names its kind without its body being read")
    func kindIsReadableAlone() throws {
        let message = try WatchLink.message(WatchTrailRequest(hikeID: Fixture.hikeID))
        #expect(WatchLink.kind(of: message) == .trailRequest)
    }

    @Test("A sent trail names its hike and its read without its body being read")
    func sentTrailStampIsReadableWithoutItsBody() throws {
        let package = WatchTrailFixture.rinnkendlsteig
        var message = try WatchLink.message(sentTrail: package)
        message["body"] = Data()
        let stamp = try #require(WatchLink.sentTrailStamp(in: message))
        #expect(stamp.hikeID == package.hikeID)
        #expect(stamp.readAt == package.sentAt)
        #expect(WatchLink.sentTrailStamp(in: try WatchLink.message(package)) == nil, "an answer is not a send")
    }

    @Test("A walk's file and what crosses beside it read back as the walk the queue was given")
    func walkCrossesAsItsFile() async throws {
        let walk = try #require(Fixture.walk)
        let directory = FileManager.default.temporaryDirectory.appending(path: "walk-file-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = WatchWalkQueue(directory: directory)
        _ = await queue.enqueue(walk)
        let file = try #require(await queue.file(of: walk.sessionID))

        let message = try WatchLink.message(
            fromFileAt: file,
            metadata: WatchLink.fileMetadata(ofWalk: walk.sessionID)
        )
        #expect(WatchLink.kind(of: message) == .recordedWalk)
        #expect(try WatchLink.recordedWalk(from: message) == walk)
    }

    /// Spelled out, because the metadata crosses to another build and outlives
    /// the one that queued it.
    @Test("What crosses beside a walk's file is its kind and its session")
    func walkMetadataNamesKindAndSession() {
        let metadata = WatchLink.fileMetadata(ofWalk: Fixture.sessionID)
        #expect(metadata as? [String: String] == [
            "kind": "recordedWalk", "session": "22222222-2222-2222-2222-222222222222",
        ])
        #expect(WatchLink.walkSessionID(inFileMetadata: metadata) == Fixture.sessionID)
        #expect(WatchLink.walkSessionID(inFileMetadata: ["session": Fixture.sessionID.uuidString]) == nil)
    }

    /// The bytes 1.8.1 writes for the fixture's walk, on its queue and across
    /// the link, with a `trailHikeID` this build no longer has.
    @Test("A walk an earlier watch build sent as a user info still reads")
    func walkInAUserInfoReads() throws {
        var walk = try #require(Fixture.walk)
        // As in the bytes, because this machine's own sum can differ in the
        // last digit.
        walk.distanceMeters = 44.478032094099596
        let body = Data("""
        {"activeSeconds":30,"distanceMeters":44.478032094099596,"elevationGainMeters":8,"elevationLossMeters":0,
        "endedAt":721692830,"fixes":[{"elevationMeters":610,"horizontalAccuracy":8,"latitude":47.55,"longitude":12.98,
        "resumesAfterPause":false,"timestamp":721692800},{"elevationMeters":618,"horizontalAccuracy":8,
        "latitude":47.5504,"longitude":12.98,"resumesAfterPause":false,"timestamp":721692830}],"schemaVersion":1,
        "sessionID":"22222222-2222-2222-2222-222222222222","startedAt":721692800,"title":"Rinnkendlsteig",
        "trailHikeID":"11111111-1111-1111-1111-111111111111"}
        """.utf8)
        let userInfo: [String: Any] = ["kind": "recordedWalk", "session": walk.sessionID.uuidString, "body": body]
        #expect(WatchLink.kind(of: userInfo) == .recordedWalk)
        #expect(try WatchLink.recordedWalk(from: userInfo) == walk)
    }

    @Test("A kind this build does not know reads as no kind rather than throwing")
    func unknownKindIsNotAFailure() {
        #expect(WatchLink.kind(of: ["kind": "somethingLater", "body": Data()]) == nil)
        #expect(WatchLink.kind(of: [:]) == nil)
    }

    @Test("A body in a format this build does not read is refused whole")
    func futureSchemaVersionIsRefused() throws {
        // Written by hand rather than by bumping the type's own constant,
        // because what is being tested is a *newer watch* — a build that
        // cannot be compiled here — talking to this one.
        let body = Data(#"{"schemaVersion":99,"hikeID":"\#(Fixture.hikeID.uuidString)"}"#.utf8)
        #expect(throws: WatchLinkFailure.unsupportedVersion(.trailRequest, found: 99, supported: 2)) {
            try WatchLink.trailRequest(from: ["kind": "trailRequest", "body": body])
        }
    }

    @Test("A known kind with nothing in it is a failure that names the kind")
    func missingBodyNamesItsKind() {
        #expect(throws: WatchLinkFailure.missingBody(.trailPackage)) {
            try WatchLink.trailPackage(from: ["kind": "trailPackage"])
        }
    }

    @Test("The right format in the wrong shape is reported as malformed")
    func malformedBodyIsReported() throws {
        let body = Data(#"{"schemaVersion":2}"#.utf8)
        #expect(throws: WatchLinkFailure.self) {
            try WatchLink.trailRequest(from: ["kind": "trailRequest", "body": body])
        }
    }

    private enum Fixture {
        static let hikeID = WatchTrailFixture.rinnkendlsteigID
        static let sessionID = UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID()
        static let stamp = WatchTrailFixture.epoch

        static var walk: WatchRecordedWalk? {
            var accumulator = WatchWalkAccumulator()
            accumulator.accept(
                latitude: 47.55,
                longitude: 12.98,
                timestamp: stamp,
                horizontalAccuracy: 8,
                elevationMeters: 610
            )
            accumulator.accept(
                latitude: 47.5504,
                longitude: 12.98,
                timestamp: stamp.addingTimeInterval(30),
                horizontalAccuracy: 8,
                elevationMeters: 618
            )
            return accumulator.recordedWalk(
                sessionID: sessionID,
                startedAt: stamp,
                endedAt: stamp.addingTimeInterval(30),
                title: "Rinnkendlsteig"
            )
        }
    }
}
