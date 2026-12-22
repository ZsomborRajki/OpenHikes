//
//  RecordingTracePauseTests.swift
//  OpenHikesTests
//
//  Where the live line breaks (#2224). A paused leg is not trail, so the
//  trace seals its chunk at a pause and names the ones still inside the live
//  matcher's window, and the widget's line is sampled with both ends of each.
//

import CoreLocation
@testable import OpenHikes
import OpenHikesShared
import Testing

@MainActor
@Suite("Recording trace pauses")
struct RecordingTracePauseTests {
    /// How far a match moves a fix here: past the trace's noise floor, as a
    /// second match of a fix it has already moved can be.
    private static let nudge = 0.00001

    /// Points about 11 m apart, numbered from `first`, the first of them the
    /// one the walk resumed at when `resumed`.
    private static func run(
        _ indices: Range<Int>,
        resumed: Bool = false,
        movedBy offset: Double = 0
    ) -> [RecordingPoint] {
        indices.map { index in
            RecordingPoint(coordinate(index, movedBy: offset), resumed: resumed && index == indices.lowerBound)
        }
    }

    private static func coordinate(_ index: Int, movedBy offset: Double = 0) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: 47 + Double(index) * 0.0001, longitude: 12.86 + offset)
    }

    private static func latitudes(_ indices: some Sequence<Int>) -> [Double] {
        indices.map { coordinate($0).latitude }
    }

    private static func trace(over points: [RecordingPoint]) -> RecordingTrace {
        let trace = RecordingTrace()
        for point in points { trace.append(point) }
        return trace
    }

    @Test("a pause is named in the widget's line, whose points are the ones it had")
    func pauseIsNamed() {
        let trace = Self.trace(over: Self.run(0..<5) + Self.run(500..<504, resumed: true))
        let line = trace.widgetPolyline()

        #expect(line.pauseIndices == [5])
        #expect(line.polyline.map(\.latitude) == Self.latitudes(Array(0..<5) + Array(500..<504)))
        #expect(trace.committedChunks.map(\.count) == [5])
        #expect(trace.pausedLeg(afterChunk: 0).map(\.latitude) == Self.latitudes([4, 500]))
        #expect(trace.recordedCoordinates.count == 9, "the reader that wants the extent still has every point")
    }

    @Test("a pause settled in the line leaves the drawn chunks alone")
    func pauseKeepsTheGeneration() {
        let trace = Self.trace(over: Self.run(0..<300))
        let generation = trace.generation
        for point in Self.run(500..<504, resumed: true) { trace.append(point) }

        #expect(trace.generation == generation, "a new one has the map draw the whole recording again")
        #expect(trace.committedChunks.map(\.count) == [RecordingTrace.chunkSize, 45])
        #expect(trace.tail.count == 4)
    }

    /// The first pause falls on the fix that fills a chunk, where what is left
    /// of the chunk after it is the one point the two share.
    @Test("two pauses, one at a chunk's end, are both named", arguments: [-1, 0, 1])
    func pauseAtAChunkBoundary(offset: Int) {
        let filled = RecordingTrace.chunkSize + offset
        let trace = Self.trace(
            over: Self.run(0..<filled)
                + Self.run(1000..<1010, resumed: true)
                + Self.run(2000..<2010, resumed: true)
        )
        let line = trace.widgetPolyline(maxPoints: 1000)

        #expect(line.pauseIndices == [filled, filled + 10])
        #expect(line.polyline.map(\.latitude)
            == Self.latitudes(Array(0..<filled) + Array(1000..<1010) + Array(2000..<2010)))
    }

    @Test("sampled to the widget's budget, a pause keeps both its ends")
    func samplingKeepsThePause() throws {
        let trace = Self.trace(over: Self.run(0..<601) + Self.run(1000..<1601, resumed: true))
        let line = trace.widgetPolyline()

        #expect(line.polyline.count == 180)
        let pause = try #require(line.pauseIndices.first)
        #expect(line.pauseIndices.count == 1)
        #expect(line.polyline[(pause - 1)...pause].map(\.latitude) == Self.latitudes([600, 1000]))
    }

    @Test("more pauses than the budget keeps still come to a line of the budget's length")
    func morePausesThanTheBudget() {
        let points = (0..<100).flatMap { Self.run(($0 * 100)..<($0 * 100 + 10), resumed: $0 > 0) }
        let line = Self.trace(over: points).widgetPolyline()

        #expect(line.polyline.count == 180)
        #expect(line.pauseIndices.count == SharedTrailSnapshot.pauseEndBudget / 2)
        let latitudes = line.polyline.map(\.latitude)
        #expect(latitudes == latitudes.sorted())
        #expect(line.pauseIndices.allSatisfy { latitudes[$0] - latitudes[$0 - 1] > 0.008 })
    }

    @Test("a fix alone between two pauses stands alone")
    func loneFix() {
        let trace = Self.trace(
            over: Self.run(0..<3) + Self.run(500..<501, resumed: true) + Self.run(900..<903, resumed: true)
        )

        #expect(trace.widgetPolyline().pauseIndices == [3, 4])
        #expect(trace.committedChunks.map(\.count) == [3, 1])
    }

    @Test("a pause named on the recording's first point breaks nothing")
    func pauseBeforeTheFirstPoint() {
        #expect(Self.trace(over: Self.run(0..<3, resumed: true)).widgetPolyline().pauseIndices.isEmpty)
        let matching = RecordingTrace()
        for point in Self.run(0..<3, resumed: true) { matching.append(point, provisional: true) }
        #expect(matching.widgetPolyline().pauseIndices.isEmpty)
    }

    // MARK: - Live matching

    @Test("a pause inside the live window breaks the tail, and a match over it keeps the break")
    func pauseInsideTheWindow() {
        let trace = RecordingTrace()
        let window = Self.run(0..<4) + Self.run(500..<503, resumed: true)
        for point in window { trace.append(point, provisional: true) }
        #expect(trace.tailPauseIndices == [4])

        let matched = Self.run(0..<4, movedBy: Self.nudge)
            + Self.run(500..<503, resumed: true, movedBy: Self.nudge)
        trace.applyLiveMatch(committing: [], provisional: matched, expectedGeneration: trace.generation)

        #expect(trace.tailPauseIndices == [4])
        #expect(trace.widgetPolyline().pauseIndices == [4])
        #expect(trace.committedChunks.isEmpty)
    }

    /// The window slides over a pause: it is settled with the points before
    /// it, then the window opens on the very fix the walk resumed at, whose
    /// mark is read by every later match of it.
    @Test("a pause the live window slides past is one pause, however often its fix is matched")
    func windowSlidesPastAPause() {
        let trace = RecordingTrace()
        let before = Self.run(0..<4)
        let after = Self.run(500..<510, resumed: true)
        for point in before + after { trace.append(point, provisional: true) }

        // Settled as far as the resumed fix, which opens the window now.
        trace.applyLiveMatch(
            committing: before + after.prefix(1),
            provisional: after,
            expectedGeneration: trace.generation
        )
        #expect(trace.committedChunks.map(\.count) == [4])
        #expect(trace.tailPauseIndices.isEmpty)
        #expect(trace.widgetPolyline().pauseIndices == [4])

        // The next match moves that fix a little, and then settles past it.
        let moved = Self.run(500..<510, resumed: true, movedBy: Self.nudge)
        trace.applyLiveMatch(committing: [], provisional: moved, expectedGeneration: trace.generation)
        #expect(trace.widgetPolyline().pauseIndices == [4])
        trace.applyLiveMatch(
            committing: Array(moved.prefix(5)),
            provisional: Array(moved.dropFirst(4)),
            expectedGeneration: trace.generation
        )
        #expect(trace.widgetPolyline().pauseIndices == [4])
        #expect(trace.committedChunks.map(\.count) == [4])
    }

    @Test("a pause that lands where a match had already drawn the same points is news")
    func aPauseAloneMovesTheTail() {
        let trace = RecordingTrace()
        for point in Self.run(0..<4) { trace.append(point, provisional: true) }
        let revision = trace.tailRevision

        trace.applyLiveMatch(
            committing: [],
            provisional: Self.run(0..<2) + Self.run(2..<4, resumed: true),
            expectedGeneration: trace.generation
        )

        #expect(trace.tailRevision != revision)
        #expect(trace.tailPauseIndices == [2])
    }

    @Test("a line rebuilt behind the live window keeps the pause in either half")
    func rebuiltLine() {
        let points = Self.run(0..<4) + Self.run(500..<510, resumed: true)
        for windowStart in [2, 4, 8] {
            let trace = RecordingTrace()
            trace.replace(stable: Array(points[...windowStart]), provisional: Array(points[windowStart...]))
            #expect(trace.widgetPolyline().pauseIndices == [4], "a window from point \(windowStart)")
            #expect(trace.widgetPolyline().polyline.count == points.count)
        }
    }
}
