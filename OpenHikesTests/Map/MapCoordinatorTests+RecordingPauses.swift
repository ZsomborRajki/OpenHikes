//
//  MapCoordinatorTests+RecordingPauses.swift
//  OpenHikesTests
//
//  How a recording's line is drawn where it was paused: broken, with the
//  dotted pause a saved hike's line has laid over the gap (#2224).
//

import CoreLocation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing

// swiftlint:disable no_magic_numbers

extension MapCoordinatorTests {
    private static func walked(_ indices: Range<Int>, resumed: Bool = false) -> [RecordingPoint] {
        indices.map { index in
            RecordingPoint(
                CLLocationCoordinate2D(latitude: 47.63 + Double(index) * 0.0001, longitude: 12.86),
                resumed: resumed && index == indices.lowerBound
            )
        }
    }

    @Test("a paused recording is drawn as two lines with the pause dotted between them")
    func recordingBreaksAtAPause() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        for point in Self.walked(0..<5) + Self.walked(100..<103, resumed: true) { recordingTrace.append(point) }
        await settle(until: "the walk away to be drawn") { coordinator.recordingTailOverlay?.pointCount == 3 }

        let before = try #require(coordinator.recordingChunkOverlays.first)
        #expect(before.pointCount == 5)
        let pause = try #require(coordinator.recordingPausedOverlays.first)
        #expect(pause.pointCount == 2)
        #expect(map.overlays.contains { $0 === pause })

        let dotted = try #require(coordinator.mapView(map, rendererFor: pause) as? MKPolylineRenderer)
        let saved = MKPolylineRenderer(polyline: pause)
        coordinator.applyPausedStyle(to: saved)
        #expect(dotted.lineDashPattern == saved.lineDashPattern, "the saved line's own dots")
        #expect(dotted.lineCap == saved.lineCap)
        #expect(dotted.strokeColor?.cgColor.alpha == saved.strokeColor?.cgColor.alpha)
        #expect(!(dotted is BorderedPolylineRenderer))

        // The next fix draws the tail again and nothing else.
        for point in Self.walked(103..<104) { recordingTrace.append(point) }
        await settle(until: "the next fix to be drawn") { coordinator.recordingTailOverlay?.pointCount == 4 }
        #expect(coordinator.recordingChunkOverlays.map(ObjectIdentifier.init) == [ObjectIdentifier(before)])
        #expect(coordinator.recordingPausedOverlays.map(ObjectIdentifier.init) == [ObjectIdentifier(pause)])
        #expect(coordinator.recordingTailPausedOverlays.isEmpty)
    }

    @Test("a pause inside the live window is dotted in the tail, and goes with it")
    func recordingBreaksInsideTheTail() async {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        for point in Self.walked(0..<5) + Self.walked(100..<103, resumed: true) {
            recordingTrace.append(point, provisional: true)
        }
        await settle(until: "the tail to be drawn in two runs") { coordinator.recordingTailOverlays.count == 2 }

        #expect(coordinator.recordingTailOverlays.map(\.pointCount) == [5, 3])
        #expect(coordinator.recordingTailPausedOverlays.map(\.pointCount) == [2])
        #expect(coordinator.recordingChunkOverlays.isEmpty)

        let drawn = coordinator.recordingTailOverlays + coordinator.recordingTailPausedOverlays
        recordingTrace.reset()
        await settle(until: "the recording to leave the map") { coordinator.recordingTailOverlays.isEmpty }
        #expect(coordinator.recordingTailPausedOverlays.isEmpty)
        #expect(!map.overlays.contains { overlay in drawn.contains { $0 === overlay } })
    }

    /// A fix alone between two pauses has no line of its own, and the chunks
    /// after it are drawn all the same.
    @Test("a fix alone between two pauses holds up nothing after it")
    func loneFixIsNoLine() async {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let points = Self.walked(0..<3) + Self.walked(100..<101, resumed: true)
            + Self.walked(200..<204, resumed: true) + Self.walked(300..<302, resumed: true)
        for point in points { recordingTrace.append(point) }
        await settle(until: "the last run to be drawn") { coordinator.recordingTailOverlay?.pointCount == 2 }

        #expect(coordinator.recordingChunkOverlays.map(\.pointCount) == [3, 4])
        #expect(coordinator.recordingPausedOverlays.count == 3)
    }
}

// swiftlint:enable no_magic_numbers
