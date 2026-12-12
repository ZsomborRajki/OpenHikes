//
//  JunctionGuideTests+ReadAgain.swift
//  OpenHikesTests
//
//  A partial walk's line read again, at its edges: the app coming back
//  while the read is under way, a line that only a download can fill, a
//  fork the new read puts a few centimetres off, and a fork beside a
//  missing region on the antimeridian.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

extension JunctionGuideTests {
    /// A hiker driven away with the walk still following parks the feed. An
    /// area comes down meanwhile, and the line is still being read when the
    /// app comes back.
    @Test("the app coming back while the line is read again listens again, for a walk parked far from it")
    func comingBackDuringAReadAgainListens() async {
        let session = walk()
        let graph = Self.twoForks()
        let guide = guide(for: session, graph: graph)
        startWalkingTheTwoForks(session)
        guide.toggle()
        await settleDelegateHop(until: "the first fork is found") { guide.isGuiding }
        feed.send(JunctionFixture.at(5000, 0))
        #expect(!feed.isRunning, "precondition: parked far from the line")

        await graph.arrive()
        guide.downloadsDidChange()
        #expect(guide.isReading, "precondition: the line is being read again")
        guide.sceneDidBecomeActive()
        #expect(feed.isRunning)

        await settleDelegateHop(until: "the line is read again") { !guide.isReading }
        #expect(guide.junctions.count == 2)
        #expect(feed.isRunning, "and it listens on once the read has landed")
    }

    /// A line through 32 regions a kilometre each, the fork in the first two
    /// and the last eight past the network's budget, held by no download.
    @Test("a line missing only regions past the budget is read again when the downloads open, not on coming back")
    func pastTheBudgetWaitsForADownload() async {
        let origin = JunctionFixture.at(0, 0).latitude
        let rule: @Sendable (CLLocationCoordinate2D) -> TrailGraphRegion? = { coordinate in
            let north = (coordinate.latitude - origin) * RouteGeometry.metersPerDegreeLatitude
            return TrailGraphRegion(zoom: 12, x: 0, y: Int((north / 1000).rounded(.down)))
        }
        let route = JunctionFixture.route
            + (1...30).map { RouteCoordinate(JunctionFixture.at(-140, 400 + Double($0) * 1000)) }
        let graph = RegionJunctionGraph(
            rule: rule,
            graphs: Dictionary(uniqueKeysWithValues: (-1...22).map { row in
                (TrailGraphRegion(zoom: 12, x: 0, y: row), JunctionFixture.fork)
            })
        )
        let session = walk()
        let guide = guide(for: session, graph: graph)
        let hike = Fixture.hike(in: context, title: "Long Trail", route: route)
        session.start(hike: hike, profile: RouteProfile(route: route))
        guide.toggle()
        await settleDelegateHop(until: "the line is read") { guide.isGuiding }
        #expect(guide.junctions.count == 1, "precondition: the fork, on the part read")

        guide.sceneDidBecomeActive()
        #expect(!guide.isReading, "coming back brings no region past the network's budget")
        guide.downloadsDidChange()
        #expect(guide.isReading, "an area coming down may")
    }

    /// ``twoForks()`` with only the first fork's region read and its
    /// distance said, then read again from a source that puts the fork two
    /// centimetres on: Overpass gives seven places, the squares six.
    @Test("a fork read again a few centimetres off is the same fork, and what was said of it is not said again")
    func forkReadAgainALittleOffIsNotSaidTwice() async {
        let session = walk()
        let graph = RegionJunctionGraph(
            south: Self.twoForksSouth(),
            north: Self.twoForksNorth(firstForkShift: 0.02),
            boundaryLatitude: JunctionFixture.at(0, 0).latitude
        )
        let guide = guide(for: session, graph: graph)
        startWalkingTheTwoForks(session)
        guide.toggle()
        await settleDelegateHop(until: "the first fork is found") { guide.isGuiding }
        for north in stride(from: -800.0, through: -540, by: 5) {
            feed.send(JunctionFixture.at(0, north))
        }
        #expect(voice.sentences.dropFirst().count == 1, "precondition: the first fork's distance is said")

        await graph.changeSouth(to: Self.twoForksSouth(firstForkShift: 0.02))
        await graph.arrive()
        guide.downloadsDidChange()
        await settleDelegateHop(until: "the line is read again") { !guide.isReading }
        #expect(guide.junctions.count == 2, "precondition: both forks")
        for north in stride(from: -535.0, through: 380, by: 5) {
            feed.send(JunctionFixture.at(0, north))
        }

        let warnings = Array(voice.sentences.dropFirst())
        #expect(warnings.count == 4, "\(warnings)")
        #expect(warnings.map { $0.hasPrefix("Keep left at the fork in ") } == [true, false, true, false])
    }

    /// The first fork twenty metres short of the regions' edge, so its
    /// ground reaches into the northern region, still missing, while the
    /// southern is read again two centimetres off.
    @Test("a fork read again a few centimetres off beside a missing region is kept once, not twice")
    func forkReadAgainALittleOffIsKeptOnce() async throws {
        let graph = RegionJunctionGraph(
            south: Self.twoForksSouth(firstForkShift: 0.02),
            north: Self.twoForksNorth(),
            boundaryLatitude: JunctionFixture.at(0, -380).latitude
        )
        let line = RouteProfile(route: Self.twoForksRoute)
        let earlier = TrailJunctionFinder.junctions(along: line, in: Self.twoForksSouth())
        #expect(earlier.count == 1, "precondition: the first fork, where it was read before")

        let found = try await TrailJunctionFinder.find(along: line, from: graph, keeping: earlier)

        #expect(found.junctions.count == 1)
        #expect(found.isPartial)
    }

    /// ``forkBesideAMissingRegionIsKept()`` on the antimeridian, by the
    /// provider's own regions, which name none past 180°: the fork ten
    /// metres west of it, its stem coming from the region east of it, which
    /// this read lacks.
    @Test("a fork beside a missing region across the antimeridian is kept")
    func forkBesideAMissingRegionAcrossTheAntimeridianIsKept() async throws {
        let provider = OverpassTrailGraphProvider(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("junctions-antimeridian-\(UUID().uuidString)"),
            transport: { _ in throw URLError(.notConnectedToInternet) }
        )
        let latitude = -16.8
        let metersPerDegree = RouteGeometry.metersPerDegreeLongitude(atLatitude: latitude)
        let fork = 180 - 10 / metersPerDegree
        let at = { (east: Double, north: Double) in
            CLLocationCoordinate2D(
                latitude: latitude + north / RouteGeometry.metersPerDegreeLatitude,
                longitude: RouteGeometry.normalizedLongitude(fork + east / metersPerDegree)
            )
        }
        let nodes = [
            TrailGraphNode(id: 0, coordinate: at(400, 0)),
            TrailGraphNode(id: 1, coordinate: at(0, 0)),
            TrailGraphNode(id: 2, coordinate: at(-400, 140)),
            TrailGraphNode(id: 3, coordinate: at(-400, -140)),
        ]
        let stem = TrailGraph(
            nodes: nodes.filter { $0.id <= 1 },
            edges: [JunctionFixture.edge(way: 0, index: 0, from: 0, to: 1)]
        )
        let arms = TrailGraph(
            nodes: nodes.filter { $0.id >= 1 },
            edges: [
                JunctionFixture.edge(way: 0, index: 1, from: 1, to: 2),
                JunctionFixture.edge(way: 1, index: 0, from: 1, to: 3),
            ]
        )
        let east = try #require(provider.region(containing: at(400, 0)))
        let west = try #require(provider.region(containing: at(0, 0)))
        #expect(east != west, "precondition: the stem comes from across the antimeridian")
        let graph = RegionJunctionGraph(
            rule: { provider.region(containing: $0) },
            graphs: [east: stem, west: arms],
            refused: [east]
        )
        let line = RouteProfile(route: [at(400, 0), at(0, 0), at(-400, 140)].map(RouteCoordinate.init))
        let earlier = TrailJunctionFinder.junctions(along: line, in: stem.merging(arms))
        #expect(earlier.count == 1, "precondition: the whole fork is a junction")

        let found = try await TrailJunctionFinder.find(along: line, from: graph, keeping: earlier)

        #expect(found.junctions == earlier)
        #expect(found.isPartial)
    }
}

// swiftlint:enable no_magic_numbers
