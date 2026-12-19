//
//  TrailStrokeTracerTests.swift
//  OpenHikesTests
//
//  A drawn line read against the trail graph and the place squares, through
//  the seams both are reached by — see *Deliberate test seams*.
//
//  What the type adds to the matcher and the plan under it is when each is
//  asked: paths only for a line meant to follow them and drawn close enough
//  to tell them apart, places only for a line that found a path, and a line
//  kept as it was drawn whenever the graph has nothing to say.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Synchronization
import Testing

@Suite("Trail stroke tracer")
struct TrailStrokeTracerTests {
    private typealias Ground = TrailStrokeGround

    /// The places a line is said to pass, and the lines it was asked about.
    private final class StubPlaces: TrailLinePlaceReading {
        private let rows: [TrailPlaceRow]
        private let lines = Mutex<[[RouteCoordinate]]>([])

        init(_ rows: [TrailPlaceRow] = []) {
            self.rows = rows
        }

        @concurrent
        func places(along line: [RouteCoordinate]) async -> [TrailPlaceRow] {
            lines.withLock { $0.append(line) }
            return rows
        }

        var askedLines: [[RouteCoordinate]] { lines.withLock(\.self) }
    }

    /// A provider whose graph cannot be had.
    private actor OfflineProvider: TrailGraphProviding {
        nonisolated func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
            TrailGraphRegion(zoom: 12, x: 1, y: 1)
        }

        func prefetch(around coordinate: CLLocationCoordinate2D) throws {
            throw URLError(.notConnectedToInternet)
        }

        func cachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> TrailGraph? { nil }

        func hasCompleteCachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> Bool { false }
    }

    private static let south = Ground.ridgeLatitudes[0]
    private static let north = Ground.ridgeLatitudes[Ground.ridgeLatitudes.count - 1]

    /// A stroke beside the whole ridge path.
    private static func ridgeStroke(reach: Double = 40) -> TrailStroke {
        Ground.stroke(
            through: [Ground.onRidge(south, eastMeters: 12), Ground.onRidge(north, eastMeters: -10)],
            reach: reach
        )
    }

    private static func tracer(
        _ provider: (any TrailGraphProviding)? = StubTrailGraphProvider(graph: Ground.graph()),
        places: StubPlaces? = nil
    ) -> TrailStrokeTracer {
        TrailStrokeTracer(graph: provider, places: places)
    }

    private static func isOnRidge(_ coordinate: RouteCoordinate) -> Bool {
        coordinate.longitude.isApproximatelyEqual(to: Ground.ridgeLongitude, absoluteTolerance: 0.00001)
    }

    // MARK: Following paths

    @Test("a line over a path is the path, from one end of the line to the other")
    func followsThePath() async throws {
        let route = await Self.tracer().trace(Self.ridgeStroke(), followingPaths: true).route(between: .apart)

        #expect(route.stops.count == 2)
        let way = try #require(route.stops.last).way
        #expect(way.allSatisfy(Self.isOnRidge))
        #expect(route.stops.first?.coordinate == way.first)
        #expect(route.stops.last?.coordinate == way.last)
    }

    @Test("a named place the line passes is a stop on it")
    func placeOnTheLineIsAStop() async throws {
        let hut = TrailPlaceRow(
            place: TrailPlace(
                coordinate: Ground.onRidge(Ground.junctionLatitude),
                name: "Saddle Hut",
                symbol: .shelter
            ),
            anchor: TrailPlaceAnchor(distanceAlongRouteMeters: 445, offRouteMeters: 4)
        )
        let places = StubPlaces([hut])

        let route = await Self.tracer(places: places)
            .trace(Self.ridgeStroke(), followingPaths: true)
            .route(between: .apart)

        #expect(route.stops.map(\.name) == ["", "Saddle Hut", ""])
        let stop = route.stops[1]
        #expect(Self.isOnRidge(stop.coordinate))
        #expect(stop.coordinate.latitude.isApproximatelyEqual(to: Ground.junctionLatitude, absoluteTolerance: 0.0002))
        // Asked once, about the line on the path and not the finger's.
        let asked = try #require(places.askedLines.first)
        #expect(places.askedLines.count == 1)
        #expect(asked.allSatisfy(Self.isOnRidge))
    }

    @Test("the route's ends are joined as they were asked for")
    func joinsTheEndsAskedFor() async {
        let last = RouteCoordinate(Ground.onRidge(Self.south, eastMeters: 9))
        let ends = TrailTraceEnds(pointsBefore: 2, start: last)

        let route = await Self.tracer().trace(Self.ridgeStroke(), followingPaths: true).route(between: ends)

        #expect(route.stops.count == 1)
        #expect(route.stops[0].way.first == last)
    }

    // MARK: Kept as drawn

    @Test("a line not meant to follow paths is kept as drawn, and no place is read")
    func keptWhenNotFollowingPaths() async {
        let places = StubPlaces()

        let route = await Self.tracer(places: places)
            .trace(Self.ridgeStroke(), followingPaths: false)
            .route(between: .apart)

        #expect(route.stops.count == 2)
        let isLoose = route.stops.allSatisfy(\.way.isEmpty)
        #expect(isLoose, "no stretch of it was put on a path")
        #expect(places.askedLines.isEmpty)
    }

    @Test("a line drawn too wide to tell paths apart is kept as drawn")
    func keptWhenDrawnTooWide() async {
        let wide = Self.ridgeStroke(reach: TrailStroke.maximumReachMeters + 50)

        let route = await Self.tracer().trace(wide, followingPaths: true).route(between: .apart)

        #expect(!route.stops.isEmpty)
        let isLoose = route.stops.allSatisfy(\.way.isEmpty)
        #expect(isLoose, "no stretch of it was put on a path")
    }

    @Test("a line with no graph to read is kept as drawn", arguments: [true, false])
    func keptWithNoGraph(hasProvider: Bool) async {
        let provider: (any TrailGraphProviding)? = hasProvider ? OfflineProvider() : nil

        let route = await Self.tracer(provider).trace(Self.ridgeStroke(), followingPaths: true).route(between: .apart)

        #expect(route.stops.count == 2)
        let isLoose = route.stops.allSatisfy(\.way.isEmpty)
        #expect(isLoose, "no stretch of it was put on a path")
    }

    @Test("a line over ground with no path is kept as drawn")
    func keptOverEmptyGround() async {
        let far = Ground.stroke(through: [
            Ground.onRidge(Self.south, eastMeters: 2000),
            Ground.onRidge(Self.north, eastMeters: 2000),
        ])

        let route = await Self.tracer().trace(far, followingPaths: true).route(between: .apart)

        #expect(route.stops.count == 2)
        let isLoose = route.stops.allSatisfy(\.way.isEmpty)
        #expect(isLoose, "no stretch of it was put on a path")
    }

    @Test("a touch that is no line comes to nothing")
    func slipComesToNothing() async {
        let slip = TrailStroke([Ground.onRidge(Self.south), Ground.onRidge(Self.south, eastMeters: 5)], reachMeters: 40)

        let route = await Self.tracer().trace(slip, followingPaths: true).route(between: .apart)

        #expect(route == .nothing)
    }

    // MARK: The graph asked for

    @Test("the graph is asked for under the line and within its reach either side")
    func corridorCoversTheReach() {
        let provider = StubTrailGraphProvider(graph: .empty)
        // The stub's regions are a tenth of a degree: this line runs 30 m
        // west of an edge between two, and reaches 100 m.
        let edge = 12.9
        let west = edge - 30 / Ground.metersPerDegreeLongitude
        let stroke = TrailStroke(
            [
                CLLocationCoordinate2D(latitude: 47.7210, longitude: west),
                CLLocationCoordinate2D(latitude: 47.7290, longitude: west),
            ],
            reachMeters: 100
        )

        let corridor = TrailStrokeTracer.corridor(for: stroke, provider: provider)

        let regions = Set(corridor.compactMap { provider.region(containing: $0) })
        #expect(regions.count == 2, "the region over the edge is within the line's reach")
        #expect(corridor.count == regions.count, "one point a region")
    }
}
