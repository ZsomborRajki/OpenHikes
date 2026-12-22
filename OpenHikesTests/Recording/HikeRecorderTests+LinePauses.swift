//
//  HikeRecorderTests+LinePauses.swift
//  OpenHikesTests
//
//  Every way a pause gets into a recording, ending as a break in the line
//  the map draws and the widgets are sent (#2224). The Live Activity, Control
//  Center, Siri and the watch all pause through ``HikeRecorder/pause()``, so
//  a pause by hand here is theirs too.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

extension HikeRecorderTests {
    private static let start = 47.63
    private static let step = 0.0001
    private static let beyondTheDrive = 47.64

    /// Fixes 11 m and ten seconds apart.
    private func walkNorth(from latitude: Double, fixes count: Int) {
        for index in 0..<count {
            clock.advance(by: 10)
            source.deliver(fix(latitude: latitude + Double(index) * Self.step))
        }
    }

    private func pauses(_ recorder: HikeRecorder) -> [Int] {
        recorder.trace.widgetPolyline().pauseIndices
    }

    private func point(_ latitude: Double, _ flags: RecordingPointFlags = []) -> RecordingPoint {
        clock.advance(by: 10)
        return RecordingPoint(
            latitude: latitude,
            longitude: 12.86,
            timestamp: clock.now,
            horizontalAccuracy: 8,
            flags: flags
        )
    }

    @Test("a pause by hand breaks the line, on the map and in what the widget is sent")
    func pauseByHandBreaksTheLine() async throws {
        let store = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: store)
        await recorder.start()
        walkNorth(from: Self.start, fixes: 3)
        let walked = recorder.stats.distanceMeters
        recorder.pause()
        clock.advance(by: 600)
        await recorder.resume()
        walkNorth(from: Self.beyondTheDrive, fixes: 3)
        recorder.pause()
        await recorder.sharedStateQueue.drain()

        #expect(pauses(recorder) == [3])
        #expect(recorder.trace.committedChunks.map(\.count) == [3])
        #expect(recorder.stats.distanceMeters < walked * 2.1, "the drive is no distance, as it never was")
        let snapshot = try #require(await store.savedSnapshots().last)
        #expect(snapshot.pauseIndices == [3])
        #expect(snapshot.polyline.count == 6)
        await recorder.discard()
    }

    @Test("a recording that was never paused sends no pauses")
    func noPauseSendsNone() async throws {
        let store = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: store)
        await recorder.start()
        walkNorth(from: Self.start, fixes: 3)
        recorder.pause()
        await recorder.sharedStateQueue.drain()

        let snapshot = try #require(await store.savedSnapshots().last)
        #expect(snapshot.polyline.count == 3)
        #expect(snapshot.pauseIndices == nil)
        await recorder.discard()
    }

    @Test("an auto-pause takes the stop's fixes off the line and breaks it where the stop began")
    func autoPauseBreaksTheLine() async {
        let recorder = makeRecorder(autoPause: true)
        await recorder.start()
        walkNorth(from: Self.start, fixes: 5)
        for _ in 0..<Int(AutoPausePolicy.standard.minimumStopSeconds / 30) {
            clock.advance(by: 30)
            source.deliver(fix(latitude: Self.start + 4.2 * Self.step, speed: 0))
        }
        await recorder.autoPause.refresh?.value
        #expect(recorder.isAutoPaused)
        #expect(recorder.trace.recordedCoordinates.count == 5)

        walkNorth(from: Self.start + 7 * Self.step, fixes: 4)
        await recorder.journalQueue.drain()

        #expect(recorder.phase == .recording)
        #expect(pauses(recorder) == [5])
        #expect(recorder.trace.recordedCoordinates.count == 9)
        await recorder.discard()
    }

    @Test("a recording recovered from its journal is broken where it was paused", arguments: [false, true])
    func recoveryBreaksTheLine(matching: Bool) async throws {
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.start(sessionID: UUID(), startedAt: clock.now)
        for latitude in [Self.start, Self.start + Self.step] { try await journal.append(point(latitude)) }
        try await journal.pause(at: clock.now)
        clock.advance(by: 600)
        try await journal.resume(at: clock.now)
        try await journal.append(point(Self.beyondTheDrive, .resumed))
        try await journal.append(point(Self.beyondTheDrive + Self.step))
        try await journal.close()

        let recorder = makeRecorder(
            trailGraphProvider: matching ? StubTrailGraphProvider(graph: matchedPathGraph()) : nil
        )
        await recorder.recoverOpenSession()

        #expect(recorder.stats.pointCount == 4)
        #expect(pauses(recorder) == [2])
        await recorder.discard()
    }

    @Test("a fix the widget took after a Resume opens the next run, and the phone's walks on from it")
    func widgetFixBreaksTheLine() async throws {
        let store = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: store)
        await recorder.start()
        walkNorth(from: Self.start, fixes: 3)
        recorder.pause()
        clock.advance(by: 600)
        await recorder.resume()
        let sessionID = try #require(recorder.sessionID)
        clock.advance(by: 20)
        let widgetFix = SharedRecordingFix(
            sessionID: sessionID,
            latitude: Self.beyondTheDrive,
            longitude: 12.86,
            timestamp: clock.now,
            horizontalAccuracy: 60
        )
        await store.setPendingFixes([widgetFix])
        recorder.sceneDidBecomeActive()
        await settleDelegateHop(until: "the widget's fix to be merged") { recorder.stats.pointCount == 4 }
        #expect(pauses(recorder) == [3])

        walkNorth(from: Self.beyondTheDrive + Self.step, fixes: 2)
        #expect(pauses(recorder) == [3], "one mark a pause")
        await recorder.discard()
    }

    @Test("a recording that takes over from a walk is broken where the walk was")
    func carriedWalkBreaksTheLine() async {
        let startedAt = clock.now
        let points = [
            point(Self.start, .carried),
            point(Self.start + Self.step, .carried),
            point(Self.beyondTheDrive, [.carried, .resumed]),
            point(Self.beyondTheDrive + Self.step, .carried),
        ]
        let recorder = makeRecorder()
        await recorder.start(carrying: RecordingSeed(startedAt: startedAt, points: points))
        walkNorth(from: Self.beyondTheDrive + 2 * Self.step, fixes: 1)

        #expect(recorder.stats.pointCount == 5)
        #expect(pauses(recorder) == [2], "and the first fix walks on from the carried line")
        await recorder.discard()
    }

    /// A trail under both runs and the drive between them, so that both are
    /// matched and a matcher asked across the pause would have had a way.
    @Test("live matching either side of a pause leaves it broken, in the window and past it")
    func liveMatchingKeepsTheBreak() async {
        let recorder = makeRecorder(trailGraphProvider: StubTrailGraphProvider(graph: longPathGraph()))
        await recorder.start()
        walkNorth(from: Self.start, fixes: 4)
        recorder.pause()
        clock.advance(by: 600)
        await recorder.resume()
        walkNorth(from: Self.beyondTheDrive, fixes: 3)
        await settleDelegateHop(until: "the window over the pause to be matched") {
            Self.isMatched(recorder)
        }
        #expect(recorder.trace.tailPauseIndices.count == 1)
        #expect(Self.longestWalkedLeg(recorder) < 50)

        walkNorth(from: Self.beyondTheDrive + 3 * Self.step, fixes: 40)
        await settleDelegateHop(until: "the window to have slid past the pause") {
            Self.isMatched(recorder) && !recorder.trace.committedChunks.isEmpty
        }
        #expect(recorder.trace.tailPauseIndices.isEmpty)
        #expect(pauses(recorder).count == 1)
        #expect(Self.longestWalkedLeg(recorder) < 50)
        await recorder.discard()
    }

    private static func isMatched(_ recorder: HikeRecorder) -> Bool {
        recorder.liveMatchingTask == nil
            && recorder.trace.tail.allSatisfy { abs($0.longitude - 12.8599) < 0.00001 }
    }

    /// The longest leg of the line that is drawn as walked, in metres.
    private static func longestWalkedLeg(_ recorder: HikeRecorder) -> Double {
        let line = recorder.trace.widgetPolyline(maxPoints: 1000)
        let runs = TrailRuns(pointCount: line.polyline.count, pauseIndices: line.pauseIndices)
        return runs.walkedLegs.map { leg in
            let from = line.polyline[leg], to = line.polyline[leg + 1]
            return RouteGeometry.distanceMeters(
                from: CLLocationCoordinate2D(latitude: from.latitude, longitude: from.longitude),
                to: CLLocationCoordinate2D(latitude: to.latitude, longitude: to.longitude)
            )
        }
        .max() ?? 0
    }

    private func longPathGraph() -> TrailGraph {
        let nodes = (0...30).map { index in
            TrailGraphNode(
                id: Int64(301 + index),
                coordinate: CLLocationCoordinate2D(latitude: 47.629 + Double(index) * 0.001, longitude: 12.8599)
            )
        }
        let edges = zip(nodes, nodes.dropFirst()).map { from, to in
            TrailGraphEdge(
                id: TrailGraphEdgeID(wayID: 301, segmentIndex: Int(from.id - 301)),
                fromNodeID: from.id,
                toNodeID: to.id,
                lengthMeters: RouteGeometry.distanceMeters(from: from.coordinate, to: to.coordinate),
                name: "Long Path",
                hikingRouteName: nil,
                sacScale: nil,
                trailVisibility: nil,
                access: nil,
                surface: nil
            )
        }
        return TrailGraph(nodes: nodes, edges: edges)
    }
}

// swiftlint:enable no_magic_numbers
