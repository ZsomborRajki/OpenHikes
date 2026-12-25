//
//  HikeActivityTests.swift
//  OpenHikesSharedTests
//
//  The Live Activity's payload. `Activity` and `ActivityContent` are unavailable
//  on macOS, where this package is tested, so what crosses to the system is a
//  plain value, and this is what checks it.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Hike activity payload")
struct HikeActivityPayloadTests {
    private static func recordingSnapshot(
        distance: Double = 4200,
        points: Int = 812,
        capturing: Bool = true,
        elapsedSeconds: TimeInterval? = nil,
        startedAt: Date = Date(timeIntervalSince1970: 1_000_000),
        updatedAt: Date = Date(timeIntervalSince1970: 1_003_600)
    ) -> SharedRecordingSnapshot {
        SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: startedAt,
            distanceMeters: distance,
            pointCount: points,
            polyline: [],
            elevationGainMeters: 320,
            averageSpeedMetersPerSecond: 1.17,
            elapsedSeconds: elapsedSeconds,
            isCapturingFixes: capturing,
            updatedAt: updatedAt
        )
    }

    private static func trailSnapshot(
        liveFix: SharedTrailSnapshot.LiveFix? = nil
    ) -> SharedTrailSnapshot {
        SharedTrailSnapshot(
            hikeID: UUID(),
            title: "Thumsee Loop",
            tintHex: "#FF9500",
            totalDistanceMeters: 10_000,
            polyline: [.init(latitude: 47.7, longitude: 12.8)],
            elevationGainMeters: 540,
            liveFix: liveFix
        )
    }

    private static func walk(
        state: SharedTrailSnapshot.Walk.State = .active,
        covered: Double = 0.5,
        activeSeconds: TimeInterval = 2700,
        metersLeft: Double? = nil
    ) -> SharedTrailSnapshot.Walk {
        SharedTrailSnapshot.Walk(
            state: state,
            coveredFraction: covered,
            activeSeconds: activeSeconds,
            metersLeft: metersLeft
        )
    }

    private static func liveFix(
        distance: Double = 6200,
        offRoute: Double = 8,
        elevation: Double? = 780
    ) -> SharedTrailSnapshot.LiveFix {
        SharedTrailSnapshot.LiveFix(
            coordinate: .init(latitude: 47.7, longitude: 12.8),
            distanceAlongRouteMeters: distance,
            offRouteMeters: offRoute,
            timestamp: .now,
            elevationMeters: elevation
        )
    }

    @Test("a recording's activity is built from the widget's own snapshot")
    func recordingIsBuiltFromTheWidgetSnapshot() {
        let snapshot = Self.recordingSnapshot()
        let attributes = HikeActivityAttributes.recording(
            from: snapshot,
            title: "Morning walk",
            tintHex: "#34C759"
        )

        #expect(attributes.subject == .recording(sessionID: snapshot.sessionID))
        // A recording has no end to measure against.
        #expect(attributes.routeDistanceMeters == nil)

        let state = HikeActivityAttributes.ContentState(recording: snapshot)
        #expect(state.distanceMeters == snapshot.distanceMeters)
        #expect(state.elevationGainMeters == snapshot.elevationGainMeters)
        #expect(state.pointCount == snapshot.pointCount)
        #expect(state.averageSpeedMetersPerSecond == snapshot.averageSpeedMetersPerSecond)
        #expect(!state.isPaused)
    }

    @Test("a recording that stopped capturing reads as paused")
    func pausedFollowsIsCapturingFixes() {
        let state = HikeActivityAttributes.ContentState(
            recording: Self.recordingSnapshot(capturing: false)
        )
        #expect(state.isPaused)
    }

    /// The view anchors a self-ticking timer at `timerStart`.
    @Test("the timer anchor reproduces the elapsed time at the update instant")
    func timerAnchorReproducesElapsed() {
        let updatedAt = Date(timeIntervalSince1970: 1_003_600)
        let state = HikeActivityAttributes.ContentState(
            distanceMeters: 100,
            elapsedSeconds: 3600,
            updatedAt: updatedAt
        )
        #expect(state.timerStart == updatedAt.addingTimeInterval(-3600))
        #expect(updatedAt.timeIntervalSince(state.timerStart) == 3600)
    }

    /// The recorder's own clock is one a clock correction does not move, so
    /// that the Lock Screen cannot jump.
    @Test("the recorder's elapsed time wins over wall-clock arithmetic", arguments: [true, false])
    func recordersElapsedWins(capturing: Bool) {
        let derived = HikeActivityAttributes.ContentState(
            recording: Self.recordingSnapshot(capturing: capturing)
        )
        #expect(derived.elapsedSeconds == 3600)

        let measured = HikeActivityAttributes.ContentState(
            recording: Self.recordingSnapshot(capturing: capturing, elapsedSeconds: 2950)
        )
        #expect(measured.elapsedSeconds == 2950)
    }

    @Test("a followed trail's activity is built from the widget's own snapshot")
    func followingIsBuiltFromTheWidgetSnapshot() {
        let snapshot = Self.trailSnapshot(liveFix: Self.liveFix())
        let attributes = HikeActivityAttributes.following(from: snapshot)

        #expect(attributes.subject == .following(hikeID: snapshot.hikeID))
        #expect(attributes.title == snapshot.title)
        #expect(attributes.tintHex == snapshot.tintHex)
        #expect(attributes.routeDistanceMeters == snapshot.totalDistanceMeters)

        let state = HikeActivityAttributes.ContentState(following: snapshot)
        #expect(state.distanceMeters == 6200)
        #expect(state.offRouteMeters == 8)
        #expect(state.currentElevationMeters == 780)
        #expect(state.elevationGainMeters == 540)
    }

    @Test("no live fix withholds the position rather than reporting zero")
    func noLiveFixWithholdsPosition() {
        let state = HikeActivityAttributes.ContentState(
            following: Self.trailSnapshot(liveFix: nil)
        )
        #expect(state.offRouteMeters == nil)
        #expect(state.currentElevationMeters == nil)
        // The trail's ascent does not depend on where the hiker is.
        #expect(state.elevationGainMeters == 540)
    }

    @Test("a walk under way is carried whole into the activity")
    func walkIsCarriedIntoTheActivity() {
        var snapshot = Self.trailSnapshot(liveFix: Self.liveFix())
        snapshot.walk = Self.walk(state: .paused)
        let state = HikeActivityAttributes.ContentState(following: snapshot)

        #expect(state.coveredFractionComplete == 0.5)
        #expect(state.runState == .paused)
        #expect(state.elapsedSeconds == 2700)
        // Coverage does not replace the position.
        #expect(state.distanceMeters == 6200)
    }

    @Test("a state written without walk keys decodes as a plain follow")
    func stateWithoutWalkKeysDecodes() throws {
        let data = Data(
            #"{"distanceMeters":6200,"runState":"running","elapsedSeconds":0,"updatedAt":0}"#.utf8
        )
        let decoded = try JSONDecoder().decode(HikeActivityAttributes.ContentState.self, from: data)
        #expect(decoded.coveredFractionComplete == nil)
        #expect(decoded.metersLeft == nil)
        #expect(decoded.runState == .running)
        #expect(decoded.distanceMeters == 6200)
    }

    /// An update can arrive while a panel is up. The app then finds that panel by
    /// its subject, and the widget draws the rest.
    @Test("a panel an installed build put up is still read")
    func attributesOfAnInstalledBuildDecode() throws {
        let hikeID = UUID()
        let data = Data("""
        {"subject":{"following":{"hikeID":"\(hikeID)"}},"title":"Thumsee Loop",
        "tintHex":"#FF9500","startedAt":788918400,"routeDistanceMeters":10000}
        """.utf8)
        let decoded = try JSONDecoder().decode(HikeActivityAttributes.self, from: data)
        #expect(decoded == HikeActivityAttributes(
            subject: .following(hikeID: hikeID),
            title: "Thumsee Loop",
            tintHex: "#FF9500",
            routeDistanceMeters: 10_000
        ))
    }

    @Test("progress agrees with the widget snapshot it was built from")
    func progressAgreesWithTheWidget() {
        let snapshot = Self.trailSnapshot(liveFix: Self.liveFix())
        let attributes = HikeActivityAttributes.following(from: snapshot)
        let state = HikeActivityAttributes.ContentState(following: snapshot)

        #expect(attributes.fractionComplete(for: state) == snapshot.fractionComplete)
        #expect(
            attributes.remainingDistanceMeters(for: state)
                == snapshot.remainingDistanceMeters
        )
    }

    /// A walk that turned back at 8 km of 10 and is now at 6.2: the way back is
    /// 6.2 km, where the position alone would read as 3.8.
    @Test("a walk's distance left is its own, on the Lock Screen as on the widget")
    func aWalksDistanceLeftIsItsOwn() {
        var snapshot = Self.trailSnapshot(liveFix: Self.liveFix())
        snapshot.walk = Self.walk(covered: 0.8, metersLeft: 6200)
        let attributes = HikeActivityAttributes.following(from: snapshot)
        let state = HikeActivityAttributes.ContentState(following: snapshot)

        #expect(state.metersLeft == 6200)
        #expect(snapshot.remainingDistanceMeters == 6200)
        #expect(attributes.remainingDistanceMeters(for: state) == snapshot.remainingDistanceMeters)

        // Off the trail the position is withheld, and so is the distance from it.
        snapshot.liveFix = nil
        let off = HikeActivityAttributes.ContentState(following: snapshot)
        #expect(attributes.remainingDistanceMeters(for: off) == nil)
        #expect(snapshot.remainingDistanceMeters == nil)
    }

    @Test("progress is absent without a fix and clamped past the end")
    func progressIsAbsentOrClamped() {
        let attributes = HikeActivityAttributes.following(
            from: Self.trailSnapshot()
        )
        #expect(attributes.fractionComplete(for: .init(distanceMeters: 0)) == nil)

        let overshot = HikeActivityAttributes.ContentState(
            distanceMeters: 12_000,
            offRouteMeters: 4
        )
        #expect(attributes.fractionComplete(for: overshot) == 1)
        #expect(attributes.remainingDistanceMeters(for: overshot) == 0)
    }

    @Test("the tap target matches the widget's")
    func deepLinksMatchTheWidget() {
        let hikeID = UUID()
        let following = HikeActivityAttributes(
            subject: .following(hikeID: hikeID),
            title: "Ridge",
            tintHex: "#000000"
        )
        #expect(following.deepLink == TrailWidgetDeepLink.url(hikeID: hikeID))
        #expect(following.subject.hikeID == hikeID)
        #expect(!following.subject.isRecording)

        let recording = HikeActivityAttributes(
            subject: .recording(sessionID: UUID()),
            title: "Recording",
            tintHex: "#000000"
        )
        #expect(recording.deepLink == TrailWidgetDeepLink.recordingURL())
        #expect(recording.subject.hikeID == nil)
        #expect(recording.subject.isRecording)
    }

    /// ActivityKit's budget for the attributes and the content state together.
    private static let activityBudgetBytes = 4096

    /// Seventeen sixty-fourths of the budget. The limit itself would let a route
    /// back in: a point encodes to about forty bytes, and the worst case sits
    /// less than forty under this line, so it leaves room for none, and the
    /// next field to arrive has to raise it.
    private static let worstCaseCeilingBytes = activityBudgetBytes * 17 / 64

    /// The attributes are sent once and the content state every twenty seconds,
    /// so an update has a bound of its own.
    private static let updateCeilingBytes = activityBudgetBytes / 8

    /// The longest name `HikeTitle` allows: 128 characters, and 498 of its 512
    /// UTF-8 bytes. This package cannot import `HikeTitle`, so a bound raised
    /// there has to be raised here by hand.
    private static let worstCaseTitle: String = {
        let name = "北アルプス表銀座縦走路 🏔"
        return name + String(repeating: "🏔", count: 128 - name.count)
    }()

    /// Every optional filled, each about as long as its type can print. By hand,
    /// because each builder leaves the other's fields `nil`.
    private static let worstCaseState = HikeActivityAttributes.ContentState(
        distanceMeters: 12_345.678901234567,
        elevationGainMeters: 1234.5678901234567,
        currentElevationMeters: 2345.6789012345678,
        averageSpeedMetersPerSecond: 1.2345678901234567,
        pointCount: Int.max,
        offRouteMeters: 3456.789012345678,
        coveredFractionComplete: 0.12345678901234567,
        secondsLeft: 34_567.890123456789,
        metersLeft: 23_456.789012345678,
        runState: .finished,
        elapsedSeconds: 456_789.01234567891,
        updatedAt: Date(timeIntervalSinceReferenceDate: 781_234_567.8912345)
    )

    /// Both, because they encode to different lengths.
    private static let worstCaseSubjects: [HikeActivityAttributes.Subject] = [
        .recording(sessionID: UUID()),
        .following(hikeID: UUID()),
    ]

    private static func worstCaseAttributes(
        subject: HikeActivityAttributes.Subject
    ) -> HikeActivityAttributes {
        HikeActivityAttributes(
            subject: subject,
            title: worstCaseTitle,
            // The longest form `Color(hex:)` accepts: "#RRGGBBAA".
            tintHex: "#FF9500FF",
            routeDistanceMeters: 123_456.78901234567
        )
    }

    @Test("the worst-case payload spends under a third of ActivityKit's 4 KB budget")
    func payloadFitsTheActivityBudget() throws {
        // A source file that lost the multi-byte characters would shrink the
        // worst case to a quarter.
        #expect(Self.worstCaseTitle.count == 128)
        #expect(Self.worstCaseTitle.utf8.count >= 480)

        let encoder = JSONEncoder()
        let stateBytes = try encoder.encode(Self.worstCaseState).count
        var largestTotal = 0

        for subject in Self.worstCaseSubjects {
            let attributeBytes = try encoder.encode(
                Self.worstCaseAttributes(subject: subject)
            ).count
            let total = attributeBytes + stateBytes
            #expect(total < Self.activityBudgetBytes, "\(subject) encoded to \(total) bytes")
            #expect(total <= Self.worstCaseCeilingBytes, "\(subject) encoded to \(total) bytes")
            largestTotal = max(largestTotal, total)
        }

        // A field added to `ContentState(following:)` and left `nil` above would
        // be weighed at nothing.
        let snapshot = Self.trailSnapshot(liveFix: Self.liveFix())
        let built = try encoder.encode(HikeActivityAttributes.following(from: snapshot)).count
            + encoder.encode(HikeActivityAttributes.ContentState(following: snapshot)).count
        #expect(built < largestTotal, "the builders encode \(built) bytes to the worst case's \(largestTotal)")
    }

    @Test("an update carries the content state alone, at a fraction of the budget")
    func everyUpdateStaysFarInsideTheBudget() throws {
        let stateBytes = try JSONEncoder().encode(Self.worstCaseState).count
        #expect(stateBytes <= Self.updateCeilingBytes, "\(stateBytes) bytes")
    }

    @Test("the payload survives a round trip")
    func payloadRoundTrips() throws {
        let snapshot = Self.trailSnapshot(liveFix: Self.liveFix())
        let attributes = HikeActivityAttributes.following(from: snapshot)
        let state = HikeActivityAttributes.ContentState(following: snapshot)

        let decodedAttributes = try JSONDecoder().decode(
            HikeActivityAttributes.self,
            from: JSONEncoder().encode(attributes)
        )
        let decodedState = try JSONDecoder().decode(
            HikeActivityAttributes.ContentState.self,
            from: JSONEncoder().encode(state)
        )
        #expect(decodedAttributes == attributes)
        #expect(decodedState == state)
    }
}
