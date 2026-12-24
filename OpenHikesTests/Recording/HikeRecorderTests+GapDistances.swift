//
//  HikeRecorderTests+GapDistances.swift
//  OpenHikesTests
//
//  How far the pedometer says a stretch with no fixes was, and what the save
//  prepares from it: the distance chooses the way the stretch is drawn, and with
//  it the hike's own. That Stop keeps the line prepared is
//  `HikeRecorderTests+Checks.swift`'s.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing

/// A pedometer that knows how far was walked from some moments on, in seconds
/// since ``FixtureFix/start``, and keeps what it was asked.
nonisolated private final class ScriptedPedometer: RecordingDistanceEvidenceSource {
    struct Stretch: Hashable {
        let start: TimeInterval
        let end: TimeInterval
    }

    private let distances: [TimeInterval: Double]
    private let heard = Mutex<Set<Stretch>>([])

    var asked: Set<Stretch> { heard.withLock { $0 } }

    init(_ distances: [TimeInterval: Double]) {
        self.distances = distances
    }

    func distance(from start: Date, to end: Date) -> Double? {
        let stretch = Stretch(
            start: start.timeIntervalSince(FixtureFix.start),
            end: end.timeIntervalSince(FixtureFix.start)
        )
        heard.withLock { _ = $0.insert(stretch) }
        return distances[stretch.start]
    }
}

extension HikeRecorderTests {
    private static let point = FixtureFix(accuracy: 5)

    /// Fixes at 0, 30, 330, 3930 and 3990 seconds. The second leg is long in
    /// time and the last one in distance; the one between them is a pause.
    @Test("the pedometer is asked about the legs without fixes alone, and each answer stays with its leg")
    func pedometerIsAskedAboutLostLegs() async {
        let pedometer = ScriptedPedometer([0: 11, 30: 410, 330: 5000, 3930: 560])
        let points = [
            Self.point(47.6300, 12.86, at: 0),
            Self.point(47.6303, 12.86, at: 30),
            Self.point(47.6310, 12.86, at: 330),
            Self.point(47.6400, 12.86, at: 3930, flags: .resumed),
            Self.point(47.6430, 12.86, at: 3990),
        ]

        let distances = await makeRecorder(distanceEvidenceSource: pedometer).gapDistances(for: points)

        #expect(distances == [2: 410, 4: 560])
        #expect(pedometer.asked == [.init(start: 30, end: 330), .init(start: 3930, end: 3990)])
    }

    @Test("a pedometer's answer that is no distance is left out", arguments: [nil, -1, .nan, .infinity] as [Double?])
    func answersThatAreNoDistanceAreLeftOut(answer: Double?) async {
        let pedometer = ScriptedPedometer(answer.map { [0: $0] } ?? [:])
        let points = [Self.point(47.63, 12.86, at: 0), Self.point(47.64, 12.86, at: 720)]

        let distances = await makeRecorder(distanceEvidenceSource: pedometer).gapDistances(for: points)

        #expect(pedometer.asked == [.init(start: 0, end: 720)])
        #expect(distances.isEmpty)
    }

    /// Two ways of much the same length lead across the stretch, so nothing but
    /// the distance can tell which was walked.
    @Test("a stretch without fixes is drawn along the way the pedometer's distance fits", arguments: [true, false])
    func pedometerChoosesTheWayDrawn(hasPedometer: Bool) async throws {
        let north = TrailGraph.fork.edges
            .filter { $0.name != "South Fork" }
            .reduce(0) { $0 + $1.lengthMeters }
        let points = [Self.point(47.6300, 12.8600, at: 0), Self.point(47.6300, 12.8640, at: 720)]
        let session = TrackJournalSession(
            metadata: TrackJournalMetadata(
                sessionID: UUID(),
                startedAt: points[0].timestamp,
                endedAt: points[1].timestamp,
                lastUpdatedAt: points[1].timestamp,
                pausedIntervals: []
            ),
            points: points
        )
        let recorder = makeRecorder(
            trailGraphProvider: StubTrailGraphProvider(graph: .fork),
            distanceEvidenceSource: hasPedometer ? ScriptedPedometer([0: north]) : nil
        )

        let prepared = try await recorder.prepareForSave(session)

        let northernmost = try #require(prepared.route.map(\.latitude).max())
        #expect((northernmost > 47.633) == hasPedometer)
        #expect((prepared.routeLengthMeters > 1000) == hasPedometer)
    }
}
