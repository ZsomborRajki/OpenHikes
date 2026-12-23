//
//  SavedRouteDistanceTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

/// What a finished hike says it was, against what the hiker watched it become.
///
/// The two used to be measured by different rules — the live readout ran
/// ``RecordingDistanceAccumulator`` over every fix while a matched save summed
/// the prepared legs — so a walk with a stop in it was saved longer than it had
/// ever been shown, and nothing named either figure as the authoritative one.
@Suite("Saved route distance")
struct SavedRouteDistanceTests {
    // MARK: Fixtures

    private let point = FixtureFix(elevation: 600, climbs: true)

    /// A walk up one straight trail with a stationary window in the middle:
    /// the hiker stands for a minute and a half and lets GPS wander, then
    /// carries on. Every leg snaps, so what gets saved is matched geometry
    /// rather than the recorded trace.
    private func stationaryWindowFixture() -> (
        graph: TrailGraph,
        points: [RecordingPoint]
    ) {
        let trail = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6340, 12.8600),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Ridge Path")]
        )
        let meter = 1 / 111_320.0
        var points: [RecordingPoint] = []
        var latitude = 47.6300
        var offset: TimeInterval = 0
        for _ in 0..<6 {
            points.append(point(latitude, 12.86010, at: offset))
            latitude += 15 * meter
            offset += 15
        }
        // Ninety seconds of standing still: five metres of wander along the
        // trail and a couple across it, which is ninety metres of legs and no
        // net displacement at all.
        let standing = latitude
        for step in 0..<9 {
            points.append(point(
                standing + Double((step % 2) * 2 - 1) * 5 * meter,
                step.isMultiple(of: 2) ? 12.860075 : 12.860125,
                at: offset
            ))
            offset += 10
        }
        latitude = standing
        for _ in 0..<6 {
            latitude += 15 * meter
            offset += 15
            points.append(point(latitude, 12.86010, at: offset))
        }
        return (trail, points)
    }

    /// The same stop seen only by Core Motion, and the shape where that
    /// matters: fixes that drift steadily enough that no thirty-second window
    /// is ever short of net displacement, every one of them flagged
    /// stationary, and the recording ending there — a hiker who stops at the
    /// top and presses stop. Nothing after the stop re-credits the drift as
    /// the displacement that ends a stationary window, so the flag is the only
    /// thing between the walk and seventy metres it never covered.
    private func driftingStationaryFixture() -> (
        graph: TrailGraph,
        points: [RecordingPoint]
    ) {
        let meter = 1 / 111_320.0
        // Noded every five metres, the way a mapped path is: a matched leg
        // across it is interpolated through the nodes rather than left as the
        // pair of fixes it spans, which is what puts unflagged points in
        // between two the recorder flagged.
        let nodes = TrailGraphNode.numbered((0..<50).map { index in
            CLLocationCoordinate2D(latitude: 47.6300 + Double(index) * 5 * meter, longitude: 12.8600)
        })
        let trail = TrailGraph(
            nodes: nodes,
            ways: [FixtureWay(id: 10, through: nodes.map(\.id), name: "Ridge Path")]
        )
        var points: [RecordingPoint] = []
        var latitude = 47.6300
        var offset: TimeInterval = 0
        for _ in 0..<6 {
            points.append(point(latitude, 12.86010, at: offset))
            latitude += 15 * meter
            offset += 15
        }
        for _ in 0..<12 {
            points.append(point(latitude, 12.86010, at: offset, flags: .motionStationary))
            latitude += 6 * meter
            offset += 10
        }
        return (trail, points)
    }

    // MARK: Tests

    /// The hiker watches one number climb for the whole walk and is then
    /// shown another one on the saved hike. Summing the matched legs instead
    /// of replaying the recording's own rule handed back the stationary window
    /// the live readout had retracted, and nothing said which figure to trust.
    @Test("a saved matched route measures distance the way the recording did")
    func matchedDistanceFollowsTheLiveAccumulator() throws {
        let fixture = stationaryWindowFixture()
        var live = RecordingDistanceAccumulator()
        for fix in fixture.points { live.append(fix) }

        let prepared = try RecordingPreparation.prepare(
            points: fixture.points,
            startedAt: fixture.points[0].timestamp,
            graph: fixture.graph
        )

        // The case only exists while matching moves the line: a raw trace kept
        // for the hike is what says the saved route is matched geometry.
        #expect(!prepared.rawRoute.isEmpty)
        let plainSum = RouteProfile(route: prepared.route).distances.last ?? 0
        #expect(
            plainSum > prepared.distanceMeters + 50,
            """
            the fixture's stationary window is worth \(plainSum) m summed \
            against \(prepared.distanceMeters) m saved — too little for the \
            two rules to disagree about
            """
        )

        #expect(
            prepared.distanceMeters.isApproximatelyEqual(to: live.distanceMeters, absoluteTolerance: 5),
            """
            the saved hike reports \(prepared.distanceMeters) m where the \
            hiker watched \(live.distanceMeters) m accumulate
            """
        )
    }

    /// Core Motion's verdict lives on the fix, and a matched leg replaces two
    /// fixes with a dozen interpolated points. Losing the flag across them
    /// left the saved route with a stop the live readout had already thrown
    /// away — the same disagreement, arriving through the other rule.
    @Test("a matched route keeps Core Motion's verdict on a drifting stop")
    func matchedDistanceKeepsMotionStationaryEvidence() throws {
        let fixture = driftingStationaryFixture()
        var live = RecordingDistanceAccumulator()
        for fix in fixture.points { live.append(fix) }

        let prepared = try RecordingPreparation.prepare(
            points: fixture.points,
            startedAt: fixture.points[0].timestamp,
            graph: fixture.graph
        )

        #expect(!prepared.rawRoute.isEmpty)
        let plainSum = RouteProfile(route: prepared.route).distances.last ?? 0
        #expect(
            plainSum > prepared.distanceMeters + 20,
            """
            the fixture's drift is worth \(plainSum) m summed against \
            \(prepared.distanceMeters) m saved — too little for the flag to \
            make a difference
            """
        )

        #expect(
            prepared.distanceMeters.isApproximatelyEqual(to: live.distanceMeters, absoluteTolerance: 5),
            """
            the saved hike reports \(prepared.distanceMeters) m where the \
            hiker watched \(live.distanceMeters) m accumulate
            """
        )
    }
}
