//
//  SharedRecordingSnapshotTests.swift
//  OpenWidgetTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Recording snapshot")
struct SharedRecordingSnapshotTests {
    @Test("the live recording payload round trips across processes")
    func codableRoundTrip() throws {
        let snapshot = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 4200,
            pointCount: 1284,
            polyline: [
                .init(latitude: 47.63, longitude: 12.86),
                .init(latitude: 47.64, longitude: 12.87),
            ],
            pauseIndices: [1],
            isCapturingFixes: false
        )

        let decoded = try JSONDecoder().decode(
            SharedRecordingSnapshot.self,
            from: JSONEncoder().encode(snapshot)
        )

        #expect(decoded == snapshot)
        #expect(decoded.title == "Recording Paused")
        #expect(decoded.statusText.contains("pts"))
    }

    /// The status line is a distance and a point count, and the Home Screen
    /// widget draws the distance as a chip — so the part it speaks is the
    /// count alone. The Lock Screen families draw the whole line and keep
    /// both. See `TrailWidgetSpeech`.
    @Test("the point count is separable from the distance beside it")
    func pointCountStandsAlone() {
        let snapshot = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 1400,
            pointCount: 320,
            polyline: []
        )

        #expect(snapshot.pointCountText == "320 pts")
        #expect(snapshot.statusText.hasSuffix(snapshot.pointCountText))
        #expect(snapshot.statusText.contains(WidgetFormat.length(meters: 1400)))
    }

    /// VoiceOver reads "km" and "mi" as letters.
    @Test("the status is spoken with its distance in words, in the region's unit", arguments: [
        ("de_DE", "4,2 Kilometer, 320 pts"),
        ("en_US", "2.6 miles, 320 pts"),
    ])
    func statusIsSpokenInWords(identifier: String, expected: String) {
        let snapshot = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 4200,
            pointCount: 320,
            polyline: []
        )
        #expect(snapshot.spokenStatusText(locale: Locale(identifier: identifier)) == expected)
    }

    /// The recorder counts from the system's uptime, so its clock is carried
    /// and not taken off the two dates, which a clock correction moves apart.
    @Test("the recording's clock is the one it carries, ticked on from when it was written")
    func carriedClock() {
        let started = Date(timeIntervalSince1970: 1_750_000_000)
        var snapshot = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: started,
            distanceMeters: 1400,
            pointCount: 320,
            polyline: [],
            elapsedSeconds: 420,
            updatedAt: started.addingTimeInterval(600)
        )
        #expect(snapshot.recordedSeconds == 420)
        #expect(snapshot.clockStart == started.addingTimeInterval(180))

        snapshot.elapsedSeconds = -5
        #expect(snapshot.recordedSeconds == 0)
        #expect(snapshot.clockStart == snapshot.updatedAt)
    }

    /// A build from before the clock was carried wrote none, and the app can
    /// be updated while that build's recording is still in the App Group.
    @Test("a payload written without a clock still decodes, and reads its dates")
    func payloadWithoutAClock() throws {
        let started = Date(timeIntervalSince1970: 1_750_000_000)
        let snapshot = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: started,
            distanceMeters: 1400,
            pointCount: 320,
            polyline: [],
            elapsedSeconds: 420,
            updatedAt: started.addingTimeInterval(600)
        )
        var fields = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any]
        )
        #expect(fields.removeValue(forKey: "elapsedSeconds") != nil)

        let decoded = try JSONDecoder().decode(
            SharedRecordingSnapshot.self,
            from: JSONSerialization.data(withJSONObject: fields)
        )
        #expect(decoded.elapsedSeconds == nil)
        #expect(decoded.recordedSeconds == 600)
        #expect(decoded.clockStart == started)
    }

    /// The app can be updated while an older build's recording is still in
    /// the App Group, and the widget draws it until the app writes again.
    @Test("a payload written without pauses still decodes, and names none")
    func payloadWithoutPauses() throws {
        let snapshot = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 1400,
            pointCount: 320,
            polyline: [.init(latitude: 47.63, longitude: 12.86), .init(latitude: 47.64, longitude: 12.87)],
            pauseIndices: [1]
        )
        var fields = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any]
        )
        #expect(fields.removeValue(forKey: "pauseIndices") != nil)

        let decoded = try SharedRecordingSnapshot.decodeCurrentFormat(
            from: JSONSerialization.data(withJSONObject: fields)
        )
        #expect(decoded.pauseIndices == nil)
        #expect(decoded.polyline == snapshot.polyline)
    }
}
