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
        let digest = WatchLibraryDigest(hikes: [Fixture.summary])
        #expect(try WatchLink.libraryDigest(from: WatchLink.message(digest)) == digest)

        let request = WatchTrailRequest(hikeID: Fixture.hikeID)
        #expect(try WatchLink.trailRequest(from: WatchLink.message(request)) == request)

        let package = Fixture.package
        #expect(try WatchLink.trailPackage(from: WatchLink.message(package)) == package)
        #expect(try WatchLink.sentTrail(from: WatchLink.message(sentTrail: package)) == package)

        let keep = WatchSentTrailRequest(hikeIDs: [Fixture.hikeID], librarySentAt: Date(timeIntervalSince1970: 1000))
        #expect(try WatchLink.sentTrailRequest(from: WatchLink.message(keep)) == keep)

        let walk = try #require(Fixture.walk)
        #expect(try WatchLink.recordedWalk(from: WatchLink.message(walk)) == walk)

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
        var message = try WatchLink.message(sentTrail: Fixture.package)
        message["body"] = Data()
        let stamp = try #require(WatchLink.sentTrailStamp(in: message))
        #expect(stamp.hikeID == Fixture.package.hikeID)
        #expect(stamp.readAt == Fixture.package.sentAt)
        #expect(WatchLink.sentTrailStamp(in: try WatchLink.message(Fixture.package)) == nil, "an answer is not a send")
    }

    @Test("A recorded walk names its session without its recording being read")
    func walkSessionIsReadableWithoutItsBody() throws {
        var message = try WatchLink.message(try #require(Fixture.walk))
        // Spelled out, because a transfer outlives the build that queued it:
        // the watch reads this key back after an update.
        #expect(message["session"] as? String == Fixture.sessionID.uuidString)
        message["body"] = Data()
        #expect(WatchLink.recordedWalkSessionID(in: message) == Fixture.sessionID)
    }

    @Test("A walk queued by a build that wrote no session beside it is still recognized")
    func walkWithoutItsSessionIsReadFromItsBody() throws {
        let message = try WatchLink.message(try #require(Fixture.walk))
        let earlier: [String: Any] = ["kind": "recordedWalk", "body": try #require(message["body"])]
        #expect(WatchLink.recordedWalkSessionID(in: earlier) == Fixture.sessionID)
    }

    @Test("Only a recorded walk names a session")
    func onlyAWalkNamesASession() throws {
        let receipt = try WatchLink.message(WatchWalkReceipt(sessionID: Fixture.sessionID))
        #expect(WatchLink.recordedWalkSessionID(in: receipt) == nil)
        var request = try WatchLink.message(WatchTrailRequest(hikeID: Fixture.hikeID))
        request["session"] = Fixture.sessionID.uuidString
        #expect(WatchLink.recordedWalkSessionID(in: request) == nil)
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
        static let hikeID = UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID()
        static let sessionID = UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID()
        static let stamp = Date(timeIntervalSince1970: 1_700_000_000)

        static let summary = SharedHikeSummary(
            id: hikeID,
            name: "Rinnkendlsteig",
            date: stamp,
            distanceMeters: 12_400,
            durationSeconds: 18_000
        )

        static let package = WatchTrailPackage(
            hikeID: hikeID,
            title: "Rinnkendlsteig",
            tintHex: "#1B7F3B",
            totalDistanceMeters: 12_400,
            points: [
                WatchTrailPoint(latitude: 47.55, longitude: 12.98, elevationMeters: 610),
                WatchTrailPoint(latitude: 47.56, longitude: 12.99, elevationMeters: 980),
            ],
            elevationGainMeters: 470,
            sentAt: stamp
        )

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
                trailHikeID: hikeID,
                title: "Rinnkendlsteig"
            )
        }
    }
}
