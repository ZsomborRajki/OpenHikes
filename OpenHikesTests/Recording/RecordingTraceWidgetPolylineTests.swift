//
//  RecordingTraceWidgetPolylineTests.swift
//  OpenHikesTests
//
//  `RecordingTrace.widgetPolyline(maxPoints:)` makes the line in every
//  `SharedRecordingSnapshot`. A sealed chunk ends on the point the next one, or
//  the tail, begins with, and the line may have it only once.
//
//  Held against the route that went in and not against that arithmetic: the
//  trace keeps coordinates bit for bit, so the comparison can be exact.
//

import CoreLocation
@testable import OpenHikes
import OpenHikesShared
import Testing

@MainActor
@Suite("Recording trace widget polyline")
struct RecordingTraceWidgetPolylineTests {
    /// Points about 1.1 m apart, past the 5 cm below which the trace drops a
    /// fix as noise, so a point's place in the result is its place here.
    static func route(_ count: Int) -> [CLLocationCoordinate2D] {
        (0..<count).map { index in
            CLLocationCoordinate2D(
                latitude: 47.63 + Double(index) * 0.00001,
                longitude: 12.86
            )
        }
    }

    static func trace(over route: [CLLocationCoordinate2D]) -> RecordingTrace {
        let trace = RecordingTrace()
        for coordinate in route {
            trace.append(coordinate)
        }
        return trace
    }

    /// Where each output coordinate sits in the route it came from. Compared
    /// exactly, because anything but the identical `Double` is a point the
    /// polyline invented.
    static func routeIndices(
        of polyline: [SharedTrailSnapshot.CodableCoordinate],
        in route: [CLLocationCoordinate2D]
    ) -> [Int] {
        let byLatitude = Dictionary(
            uniqueKeysWithValues: route.enumerated().map { ($0.element.latitude, $0.offset) }
        )
        return polyline.compactMap { byLatitude[$0.latitude] }
    }

    /// Long enough to seal two chunks and still end mid-chunk, so the line
    /// crosses both kinds of seam.
    static let multiChunkPointCount = 600

    // MARK: Degenerate inputs

    @Test("a trace with nothing in it publishes no line")
    func emptyTraceProducesNothing() {
        #expect(RecordingTrace().widgetPolyline().polyline.isEmpty)
    }

    /// The sampling keeps a line's two ends whatever it is asked for, so a
    /// budget below two has to be answered before it.
    @Test("a budget of no points publishes no line")
    func zeroBudgetProducesNothing() {
        let trace = Self.trace(over: Self.route(5))

        #expect(trace.widgetPolyline(maxPoints: 0).polyline.isEmpty)
        #expect(
            trace.widgetPolyline(maxPoints: 1).polyline.count == 1,
            "otherwise the empty result above says nothing about the budget"
        )
    }

    @Test("a single fix is carried through as a single point")
    func singleFixIsCarriedThrough() throws {
        let route = Self.route(1)
        let polyline = Self.trace(over: route).widgetPolyline().polyline

        #expect(polyline.count == 1)
        let only = try #require(polyline.first)
        #expect(only.latitude == route[0].latitude)
        #expect(only.longitude == route[0].longitude)
    }

    // MARK: Identity

    @Test("a route inside the budget is published whole and in order")
    func shortRouteIsPublishedUnchanged() {
        let route = Self.route(40)
        let polyline = Self.trace(over: route).widgetPolyline().polyline

        #expect(polyline.map(\.latitude) == route.map(\.latitude))
        #expect(polyline.map(\.longitude) == route.map(\.longitude))
    }

    /// Counting the seams' points twice would make this line two points longer
    /// than the walk.
    @Test("a route spanning several sealed chunks publishes each point once")
    func sealedChunksArePublishedWithoutTheirSeams() {
        let route = Self.route(Self.multiChunkPointCount)
        let trace = Self.trace(over: route)

        // Without these the assertion below would pass on a trace that never
        // sealed anything.
        #expect(trace.committedChunks.count == 2)
        #expect(trace.tail.count > 1, "and the walk has to end mid-chunk, so the tail overlaps too")

        let generousBudget = Self.multiChunkPointCount * 2
        let polyline = trace.widgetPolyline(maxPoints: generousBudget).polyline
        #expect(polyline.count == route.count)
        #expect(polyline.map(\.latitude) == route.map(\.latitude))
    }

    // MARK: Downsampling

    @Test("a route past the budget keeps its ends, its order and its count")
    func longRouteIsDownsampledInPlace() {
        let route = Self.route(Self.multiChunkPointCount)
        let budget = 180
        let polyline = Self.trace(over: route).widgetPolyline(maxPoints: budget).polyline

        #expect(polyline.count == budget)
        let indices = Self.routeIndices(of: polyline, in: route)
        #expect(indices.count == polyline.count, "every published point must be a point of the route")
        #expect(indices.first == 0)
        #expect(indices.last == route.count - 1)
        #expect(
            zip(indices, indices.dropFirst()).allSatisfy { $0 < $1 },
            "a widget line that doubled back would be drawn doubling back"
        )
    }

    /// Whatever the recording's length and the budget, the line is as long as
    /// the budget allows, starts where the walk started, ends where it has got
    /// to, and never goes backwards.
    @Test("any route and any budget downsample to an exact, ordered line")
    func downsamplingHoldsForEveryShape() {
        var generator = SeededGenerator()
        let seed = generator.seed
        let sweeps = 30
        let longestRoute = 520
        let largestBudget = 400
        for _ in 0..<sweeps {
            let route = Self.route(Int.random(in: 1...longestRoute, using: &generator))
            let budget = Int.random(in: 1...largestBudget, using: &generator)
            let polyline = Self.trace(over: route).widgetPolyline(maxPoints: budget).polyline
            let expectedCount = min(budget, route.count)
            let context = "\(route.count) points, budget \(budget) (seed \(seed))"

            #expect(polyline.count == expectedCount, "\(context)")
            let indices = Self.routeIndices(of: polyline, in: route)
            #expect(indices.count == polyline.count, "invented a point: \(context)")
            #expect(indices.first == 0, "\(context)")
            #expect(
                zip(indices, indices.dropFirst()).allSatisfy { $0 < $1 },
                "not strictly forward: \(context)"
            )
            // A budget of one has only the start to spend itself on.
            if expectedCount > 1 {
                #expect(indices.last == route.count - 1, "\(context)")
            }
        }
    }
}
