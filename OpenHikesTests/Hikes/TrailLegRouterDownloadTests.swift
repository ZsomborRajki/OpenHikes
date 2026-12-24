//
//  TrailLegRouterDownloadTests.swift
//  OpenHikesTests
//
//  A drawn leg the hiking router has settled, and an area downloaded over its
//  ground afterwards, which changes what the provider reads there
//  (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``).
//
//  - **A leg settled before an area came down over its ground is asked
//    again**, drawn straight or along half a graph, and one whose ground is
//    unchanged is not.
//  - **An area that comes down while a leg is being asked about leaves that
//    answer to be asked again**, since the graph it was worked out over may
//    be the one from before.
//  - **A leg asked about once an area has opened is worked out over it**,
//    and does not wait on a request for its region sent before.
//  - **The router says which answers a download has put out of date**, and
//    reads no graph to say it: the maker asks again about those alone.
//  - **An area going leaves a leg as a router made afresh draws it**: the
//    provider keeps what it read out of the newer build that went.
//
//  Over stub downloads or a stub provider, and never the network: see
//  *Deliberate test seams*.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// Two regions either side of a line of longitude, each answered from a
/// graph of its own, and the moment an area holding each came down.
///
/// A region can be withheld, failing as a phone with no signal does, until
/// an area holding it comes down. And an area can be set to come down while
/// the next graph is being read: read before it, as the provider can read a
/// region a moment before the downloads open.
nonisolated private final class DownloadedGroundProvider: TrailGraphProviding {
    static let boundaryLongitude = 12.8
    static let west = TrailGraphRegion(zoom: 12, x: 0, y: 0)
    static let east = TrailGraphRegion(zoom: 12, x: 1, y: 0)

    private struct Landing {
        let graph: TrailGraph
        let region: TrailGraphRegion
        let arrival: Date
    }

    private struct State {
        var graphs: [TrailGraphRegion: TrailGraph]
        var withheld: Set<TrailGraphRegion>
        var arrivals: [TrailGraphRegion: Date] = [:]
        var landing: Landing?
        var reads = 0
    }

    private let state: Mutex<State>

    init(graphs: [TrailGraphRegion: TrailGraph], withholding withheld: Set<TrailGraphRegion> = []) {
        state = Mutex(State(graphs: graphs, withheld: withheld))
    }

    /// How many graphs were read: how many times the router asked.
    var reads: Int { state.withLock { $0.reads } }

    func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
        coordinate.longitude < Self.boundaryLongitude ? Self.west : Self.east
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) throws {
        guard let region = region(containing: coordinate),
              state.withLock({ $0.withheld.contains(region) }) else { return }
        throw URLError(.notConnectedToInternet)
    }

    /// Every region the coordinates cross that is not withheld, merged west
    /// to east; then the area set to come down while it was read, if any.
    func cachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> TrailGraph? {
        let regions = Set(coordinates.compactMap(region(containing:)))
        return state.withLock { state in
            state.reads += 1
            var merged: TrailGraph?
            for region in regions.subtracting(state.withheld).sorted(by: { $0.x < $1.x }) {
                guard let graph = state.graphs[region] else { continue }
                merged = merged?.merging(graph) ?? graph
            }
            if let landing = state.landing {
                state.landing = nil
                Self.land(landing, in: &state)
            }
            return merged
        }
    }

    func isKept(around coordinate: CLLocationCoordinate2D) -> Bool {
        guard let region = region(containing: coordinate) else { return false }
        return state.withLock { !$0.withheld.contains(region) }
    }

    func downloadArrival(of region: TrailGraphRegion) -> Date? {
        state.withLock { $0.arrivals[region] }
    }

    /// An area holding `region` came down at `arrival`, with `graph` in it.
    func install(_ graph: TrailGraph, in region: TrailGraphRegion, at arrival: Date) {
        state.withLock { Self.land(Landing(graph: graph, region: region, arrival: arrival), in: &$0) }
    }

    /// The same, as the next graph is read, once it has been.
    func installDuringNextRead(_ graph: TrailGraph, in region: TrailGraphRegion, at arrival: Date) {
        state.withLock { $0.landing = Landing(graph: graph, region: region, arrival: arrival) }
    }

    /// The area holding `region` went.
    func uninstall(_ region: TrailGraphRegion) {
        state.withLock { $0.arrivals[region] = nil }
    }

    private static func land(_ landing: Landing, in state: inout State) {
        state.graphs[landing.region] = landing.graph
        state.withheld.remove(landing.region)
        state.arrivals[landing.region] = landing.arrival
    }
}

@Suite("Trail leg router over downloaded ground")
struct TrailLegRouterDownloadTests {
    /// A leg from the western region to the eastern one, and the ways about
    /// it: the long way round, north of the straight line and across the
    /// boundary, so the western region's answer holds it whole, as Overpass
    /// gives every way that crosses a region; and a short cut off it that is
    /// east of the boundary throughout, so only the eastern region's has it.
    private enum Ground {
        static let start = CLLocationCoordinate2D(latitude: 47.7000, longitude: 12.7900)
        static let north = CLLocationCoordinate2D(latitude: 47.7060, longitude: 12.7900)
        /// Where the short cut leaves the long way, just east of the boundary.
        static let fork = CLLocationCoordinate2D(latitude: 47.7060, longitude: 12.8020)
        static let corner = CLLocationCoordinate2D(latitude: 47.7060, longitude: 12.8140)
        static let end = CLLocationCoordinate2D(latitude: 47.7000, longitude: 12.8140)
    }

    private static let longWay = TrailGraph(
        nodes: TrailGraphNode.numbered([Ground.start, Ground.north, Ground.fork, Ground.corner, Ground.end]),
        ways: [FixtureWay(id: 10, through: [1, 2, 3, 4, 5], highway: "path")]
    )
    private static let shortCut = TrailGraph(
        nodes: [TrailGraphNode(id: 3, coordinate: Ground.fork), TrailGraphNode(id: 5, coordinate: Ground.end)],
        ways: [FixtureWay(id: 20, through: [3, 5], highway: "path")]
    )
    /// The eastern region with both: the long way crosses into it too.
    private static let eastern = longWay.merging(shortCut)
    /// When an area came down, for a case that reads no clock.
    private static let arrival = Date(timeIntervalSinceReferenceDate: 0)

    private static func ends(_ start: CLLocationCoordinate2D, _ end: CLLocationCoordinate2D) -> TrailLegEnds {
        TrailLegEnds(from: TrailWaypoint(coordinate: start), to: TrailWaypoint(coordinate: end))
    }

    // MARK: The provider a launch builds

    /// The two ends of `TrailGraphSquareLibraryTests.localPath`, the path an
    /// area brings in the cases through the real provider, in the region
    /// `OverpassTrailGraphDownloadsTests.name` names.
    private static let pathEnds = ends(
        CLLocationCoordinate2D(latitude: 47.630, longitude: 12.86),
        CLLocationCoordinate2D(latitude: 47.631, longitude: 12.86)
    )
    /// The region holding that path, as a download holds it.
    private static let pathSquare = OverpassTrailGraphDownloadsTests.square

    /// The trail maker's provider over `server` and `downloads`, keeping its
    /// regions in `directory`, with Overpass out of reach.
    private static func provider(
        in directory: URL,
        downloads: StubDownloadedSquares,
        clock: TestClock,
        server: any TrailCellFetching = StubTrailCellDatabase()
    ) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(
            directory: directory,
            clock: clock.read,
            squares: TrailGraphSquareLibrary(server: server, downloads: downloads, clock: clock.read),
            transport: { _ in throw URLError(.notConnectedToInternet) }
        )
    }

    private static func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("trail-leg-router-downloads-\(UUID().uuidString)")
    }

    // MARK: A download over the leg's ground

    /// The issue's own sequence, through the provider a launch builds: the
    /// tile server has nothing in the region, so the leg is drawn straight
    /// with no mapped path, and then an area comes down holding a path
    /// there.
    @Test("a leg settled with no mapped path follows the path an area downloaded since brings")
    func downloadBringsAPath() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let downloads = StubDownloadedSquares()
        // The server's archive, whole, with nothing in the region.
        let provider = Self.provider(in: directory, downloads: downloads, clock: clock)
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.pathEnds

        let before = try #require(await router.route(ends))
        clock.advance(by: 60)
        downloads.install(Self.pathSquare, as: OverpassTrailGraphDownloadsTests.name, at: clock.now)
        clock.advance(by: 60)
        let after = try #require(await router.route(ends))
        let fresh = try #require(await OverpassTrailLegRouter(provider: provider).route(ends))

        #expect(before.snap == .unmapped(.noPathBetween))
        #expect(fresh.snap == .snapped, "a router made now routes the leg over the download")
        #expect(after == fresh, "and so does the one that answered before the download came")
    }

    /// A leg across both regions while the eastern one could not be fetched:
    /// the long way round joins its ends in the western region's answer, so
    /// it is drawn and kept. The eastern region then comes down in an area,
    /// with the short cut.
    @Test("a leg drawn along half a graph takes the short cut its missing region brings when it comes down")
    func downloadFillsTheMissingRegion() async throws {
        let provider = DownloadedGroundProvider(
            graphs: [DownloadedGroundProvider.west: Self.longWay],
            withholding: [DownloadedGroundProvider.east]
        )
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.ends(Ground.start, Ground.end)

        let before = try #require(await router.route(ends))
        provider.install(Self.eastern, in: DownloadedGroundProvider.east, at: Self.arrival)
        let after = try #require(await router.route(ends))

        #expect(before.snap == .snapped, "the long way is drawn")
        #expect(provider.reads == 2, "the leg is asked about again")
        #expect(after.snap == .snapped)
        #expect(after.distanceMeters < before.distanceMeters - 100, "along the short cut")
    }

    // MARK: Ground that has not changed

    /// A leg in the western region, asked about twice, then again after an
    /// area comes down over the eastern one alone.
    @Test("a leg whose ground is unchanged is asked about once, and an area elsewhere changes nothing")
    func unchangedGroundKeepsTheAnswer() async throws {
        let provider = DownloadedGroundProvider(graphs: [DownloadedGroundProvider.west: Self.longWay])
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.ends(Ground.start, Ground.north)

        let first = try #require(await router.route(ends))
        let second = try #require(await router.route(ends))
        provider.install(Self.eastern, in: DownloadedGroundProvider.east, at: Self.arrival)
        let third = try #require(await router.route(ends))

        #expect(first.snap == .snapped)
        #expect(second == first)
        #expect(third == first)
        #expect(provider.reads == 1, "every answer after the first is the one kept")
    }

    // MARK: Which answers are out of date

    /// A leg in the western region, as areas come down and go.
    @Test("an answer is out of date once an area comes down or is replaced over its ground, until asked again")
    func aDownloadOutdatesAnAnswer() async throws {
        let provider = DownloadedGroundProvider(graphs: [:])
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.ends(Ground.start, Ground.north)
        _ = try #require(await router.route(ends))
        #expect(await router.outdated(among: [ends]).isEmpty, "nothing has come down")

        provider.install(Self.eastern, in: DownloadedGroundProvider.east, at: Self.arrival)
        #expect(await router.outdated(among: [ends]).isEmpty, "an area came down elsewhere")

        for cameDown in [Self.arrival, Self.arrival.addingTimeInterval(60)] {
            provider.install(Self.longWay, in: DownloadedGroundProvider.west, at: cameDown)
            let reads = provider.reads
            #expect(await router.outdated(among: [ends]) == [ends])
            #expect(provider.reads == reads, "saying so reads no graph")
            _ = try #require(await router.route(ends))
            #expect(await router.outdated(among: [ends]).isEmpty, "answered over the area")
        }

        provider.uninstall(DownloadedGroundProvider.west)
        #expect(await router.outdated(among: [ends]).isEmpty, "an area that goes brings no path")
    }

    /// Pushed out of the cache by legs too long to read a graph for.
    @Test("an answer the router no longer keeps is out of date only where an area is down")
    func anAnswerLetGoOf() async throws {
        let provider = DownloadedGroundProvider(graphs: [:])
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.ends(Ground.start, Ground.north)
        _ = try #require(await router.route(ends))
        for step in 0..<TrailLegAnswerCache<TrailLegRoute>().capacity {
            let far = CLLocationCoordinate2D(latitude: 48 + Double(step) / 1000, longitude: Ground.start.longitude)
            _ = try #require(await router.route(Self.ends(Ground.start, far)))
        }
        try #require(provider.reads == 1, "a leg too long to look up reads nothing")

        #expect(await router.outdated(among: [ends]).isEmpty)
        provider.install(Self.longWay, in: DownloadedGroundProvider.west, at: Self.arrival)
        #expect(await router.outdated(among: [ends]) == [ends])
    }

    // MARK: A download while the leg is asked about

    /// Nothing mapped in either region, and an area holding the eastern one
    /// comes down while the leg's graph is being read, after the read: the
    /// answer is about the ground as it was.
    @Test("an area that comes down while a leg is asked about leaves the answer to be asked again")
    func downloadDuringTheQuestion() async throws {
        let provider = DownloadedGroundProvider(graphs: [:])
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.ends(Ground.start, Ground.end)
        provider.installDuringNextRead(Self.eastern, in: DownloadedGroundProvider.east, at: Self.arrival)

        let before = try #require(await router.route(ends))
        let after = try #require(await router.route(ends))

        #expect(before.snap == .unmapped(.noPathBetween))
        #expect(provider.reads == 2, "the leg is asked about again")
        #expect(after.snap == .snapped)
    }

    /// The same through the provider a launch builds, where it is the
    /// provider's copy of the region that would keep the ground from before:
    /// the server's answer, with nothing in the region, is still out as an
    /// area holding a path there opens, and lands after the area's arrival.
    @Test(
        "a leg asked about while the server's answer was out as an area opened follows the area's path",
        .timeLimit(.minutes(1))
    )
    func downloadUnderTheServersAnswer() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let downloads = StubDownloadedSquares()
        let server = HeldTrailGraphServer(holding: OverpassTrailGraphDownloadsTests.name)
        let provider = Self.provider(in: directory, downloads: downloads, clock: clock, server: server)
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.pathEnds

        let asking = Task { await router.route(ends) }
        await server.untilAsked()
        clock.advance(by: 60)
        downloads.install(Self.pathSquare, as: OverpassTrailGraphDownloadsTests.name, at: clock.now)
        clock.advance(by: 60)
        server.answer()
        let before = try #require(await asking.value)
        let after = try #require(await router.route(ends))
        let fresh = try #require(await OverpassTrailLegRouter(provider: provider).route(ends))

        #expect(before.snap == .unmapped(.noPathBetween), "the server's answer, from before the area")
        #expect(after.snap == .snapped, "asked again, over the area's path")
        #expect(after == fresh)
        #expect(downloads.reads == 1, "the region is read out of the area once, and kept")
    }

    /// The other way round: a request for the region went out before an
    /// area holding a path there opened, for a recording or a leg given up
    /// on, and is still out when the leg is asked about. The leg's ground
    /// already names the area, so the answer it is kept under has to be the
    /// area's, and not that request's.
    @Test(
        "a leg asked about once an area opened is worked out over it, not over a request sent before",
        .timeLimit(.minutes(1))
    )
    func requestFromBeforeTheArea() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let downloads = StubDownloadedSquares()
        let name = OverpassTrailGraphDownloadsTests.name
        let server = HeldTrailGraphServer(holding: name)
        let provider = Self.provider(in: directory, downloads: downloads, clock: clock, server: server)
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.pathEnds
        let region = try #require(provider.region(containing: ends.startCoordinate))

        let earlier = Task { try await provider.prefetch(around: ends.startCoordinate) }
        await server.untilAsked()
        clock.advance(by: 60)
        downloads.install(Self.pathSquare, as: name, at: clock.now)
        clock.advance(by: 60)
        let asking = Task { await router.route(ends) }
        // Until the leg has joined the request from before, or read the area
        // without it: the request answers only once a leg that joined it
        // would be handed that answer.
        await settleDelegateHop(until: "the leg to join the request or read the area") {
            if downloads.reads > 0 { return true }
            return await provider.waiterCount(for: region) >= 2
        }
        server.answer()
        try await earlier.value
        let first = try #require(await asking.value)
        let second = try #require(await router.route(ends))
        let fresh = try #require(await OverpassTrailLegRouter(provider: provider).route(ends))

        #expect(first.snap == .snapped, "over the area's path")
        #expect(second == first)
        #expect(fresh == first, "as a router made now draws it")
        #expect(server.requests == 1, "the server was asked only before the area opened")
    }

    // MARK: An area going

    /// Two areas hold the region: the newer build, with a path there, came
    /// down first, and an older one without it came down later, so the
    /// region's arrival is the older one's while the newer build serves it.
    /// The newer area then goes: the older one serves the region, and its
    /// arrival is unchanged. The leg is not asked again, and need not be:
    /// the provider keeps the region it read out of the newer build, so a
    /// router made afresh over it draws the leg the same way. Only a
    /// provider that never read the region would read the older build.
    @Test("an area going leaves a leg as a router made afresh draws it, over the newer build the provider keeps")
    func areaGoingLeavesTheLeg() async throws {
        let directory = Self.scratchDirectory()
        let elsewhere = Self.scratchDirectory()
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        let clock = TestClock()
        let downloads = StubDownloadedSquares()
        let name = OverpassTrailGraphDownloadsTests.name
        let installedAt = clock.now
        downloads.install(Self.pathSquare, as: name, at: installedAt)
        clock.advance(by: 60)
        let provider = Self.provider(in: directory, downloads: downloads, clock: clock)
        let router = OverpassTrailLegRouter(provider: provider)
        let ends = Self.pathEnds

        let before = try #require(await router.route(ends))
        clock.advance(by: 60)
        // What the region reads as once the newer area has gone: the older
        // build, with the arrival it had all along.
        downloads.install(OverpassTrailGraphDownloadsTests.empty, as: name, at: installedAt)
        let after = try #require(await router.route(ends))
        let fresh = try #require(await OverpassTrailLegRouter(provider: provider).route(ends))
        let cold = Self.provider(in: elsewhere, downloads: downloads, clock: clock)
        let afresh = try #require(await OverpassTrailLegRouter(provider: cold).route(ends))

        #expect(before.snap == .snapped, "over the newer build's path")
        #expect(after == before, "not asked again")
        #expect(fresh == after, "as a router made now over the same provider draws it")
        #expect(afresh.snap == .unmapped(.noPathBetween), "precondition: the older build has no path there")
    }
}
