//
//  JunctionGuideTests+PartialGraph.swift
//  OpenHikesTests
//
//  A walk whose graph was read with a region missing: one area of the line
//  read, the next not downloaded yet or out of signal. The guide says what
//  the part it has holds, and reads the line again when the rest could be
//  had, keeping what it has already said on the walk. A line read whole is
//  not read again, junctions or none.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

/// A graph in two regions, split along a line of latitude: the southern one
/// answers, and the northern one refuses as ground with no signal and
/// nothing downloaded does, until the suite says it has arrived. The suite
/// can take the southern one away too, as an offline map deleted, or a copy
/// evicted, with no signal to fetch it again does, or change what it holds.
///
/// What a region it refused leaves behind is nothing: a stub that answered
/// ``cachedGraph(covering:)`` for it after a failed prefetch would hand the
/// guide the whole graph on its first read.
private actor HalfReadJunctionGraph: TrailGraphProviding {
    private static let south = TrailGraphRegion(zoom: 12, x: 1, y: 1)
    private static let north = TrailGraphRegion(zoom: 12, x: 1, y: 0)

    private let boundaryLatitude: Double
    private var graphs: [TrailGraphRegion: TrailGraph]
    private var refused: Set<TrailGraphRegion> = [north]

    /// - Parameter boundaryLatitude: where the regions meet; a point on it
    ///   is in the northern one.
    init(south: TrailGraph, north: TrailGraph, boundaryLatitude: Double) {
        self.boundaryLatitude = boundaryLatitude
        graphs = [Self.south: south, Self.north: north]
    }

    /// The northern region comes down.
    func arrive() { refused.remove(Self.north) }

    /// The southern region holds `graph` from now on, or can no longer be
    /// read at all.
    func changeSouth(to graph: TrailGraph?) {
        graphs[Self.south] = graph
        if graph == nil { refused.insert(Self.south) } else { refused.remove(Self.south) }
    }

    nonisolated func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
        coordinate.latitude < boundaryLatitude ? Self.south : Self.north
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) throws {
        guard let region = region(containing: coordinate), refused.contains(region) else { return }
        throw URLError(.notConnectedToInternet)
    }

    func cachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> TrailGraph? {
        var merged: TrailGraph?
        for region in readable(coordinates) {
            guard let graph = graphs[region] else { continue }
            merged = merged?.merging(graph) ?? graph
        }
        return merged
    }

    func hasCompleteCachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> Bool {
        readable(coordinates).count == Set(coordinates.compactMap(region(containing:))).count
    }

    /// The regions `coordinates` cross that can be read now, south first.
    private func readable(_ coordinates: [CLLocationCoordinate2D]) -> [TrailGraphRegion] {
        Set(coordinates.compactMap(region(containing:)))
            .subtracting(refused)
            .sorted { $0.y > $1.y }
    }
}

extension JunctionGuideTests {
    /// ``JunctionFixture/fork`` with its stem in the southern region and both
    /// arms, the fork's node with them, in the northern: read alone, the
    /// stem is one trail, with no junction on it, and so are the arms.
    ///
    /// - Parameter boundaryNorth: how far north of the fork, in metres, the
    ///   regions meet; south of it, the fork is a few steps into the
    ///   northern region and its stem crosses into the southern.
    private static func forkWithItsArmsMissing(boundaryNorth: Double = 0) -> HalfReadJunctionGraph {
        let fork = JunctionFixture.fork
        return HalfReadJunctionGraph(
            south: TrailGraph(
                nodes: fork.nodes.filter { $0.id <= 1 },
                edges: fork.edges.filter { $0.toNodeID == 1 }
            ),
            north: TrailGraph(
                nodes: fork.nodes.filter { $0.id >= 1 },
                edges: fork.edges.filter { $0.fromNodeID == 1 }
            ),
            boundaryLatitude: JunctionFixture.at(0, boundaryNorth).latitude
        )
    }

    private func startWalkingTheFork(_ session: TrailWalkSession) {
        let hike = Fixture.hike(in: context, title: "Fork Trail", route: JunctionFixture.route)
        session.start(hike: hike, profile: RouteProfile(route: JunctionFixture.route))
    }

    @Test("a graph read without the fork's region is read again when the downloads open, and the fork is said")
    func partialGraphIsReadAgainWhenTheDownloadsOpen() async {
        let session = walk()
        let graph = Self.forkWithItsArmsMissing()
        let guide = guide(for: session, graph: graph)
        startWalkingTheFork(session)
        guide.toggle()
        await settleDelegateHop(until: "the part of the graph there is has been read") { guide.isGuiding }
        #expect(guide.junctions.isEmpty, "precondition: the stem alone has no junction")
        #expect(!feed.isRunning)

        await graph.arrive()
        guide.downloadsDidChange()
        await settleDelegateHop(until: "the fork's region is read") { !guide.junctions.isEmpty }

        #expect(guide.junctions.map(\.towardsEnd) == [.keepLeft])
        #expect(feed.isRunning)
        // Read whole now: the next openings and foregrounds ask for nothing.
        guide.downloadsDidChange()
        guide.sceneDidBecomeActive()
        #expect(!guide.isReading)
    }

    @Test("a line read whole with no junction on it is not read again when the downloads open or the app comes back")
    func wholeGraphWithoutJunctionsIsNotReadAgain() async {
        let session = walk()
        // The stem and the left arm alone: one trail, no fork.
        let oneTrail = TrailGraph(
            nodes: JunctionFixture.fork.nodes.filter { $0.id != 3 },
            edges: JunctionFixture.fork.edges.filter { $0.toNodeID != 3 }
        )
        let guide = guide(for: session, graph: StubTrailGraphProvider(graph: oneTrail))
        startWalkingTheFork(session)
        guide.toggle()
        await settleDelegateHop(until: "the walk's line is read") { guide.isGuiding }
        #expect(guide.junctions.isEmpty, "precondition: a line with nothing to say")

        guide.downloadsDidChange()
        #expect(!guide.isReading)
        guide.sceneDidBecomeActive()
        #expect(!guide.isReading)
        #expect(!feed.isRunning)
    }

    @Test("a graph read without the fork's region is read again when the app comes back")
    func partialGraphIsReadAgainInTheForeground() async {
        let session = walk()
        let graph = Self.forkWithItsArmsMissing()
        let guide = guide(for: session, graph: graph)
        startWalkingTheFork(session)
        guide.toggle()
        await settleDelegateHop(until: "the part of the graph there is has been read") { guide.isGuiding }

        await graph.arrive()
        guide.sceneDidBecomeActive()
        await settleDelegateHop(until: "the fork's region is read") { !guide.junctions.isEmpty }

        #expect(guide.junctions.map(\.towardsEnd) == [.keepLeft])
        #expect(feed.isRunning)
    }

    /// Two forks 800 m apart along one line: up a stem to a fork that keeps
    /// left of a way bearing off north-north-east, in the southern region, on
    /// to a second fork in the northern, and left again there.
    private static func twoForks() -> (graph: HalfReadJunctionGraph, route: [RouteCoordinate]) {
        let graph = HalfReadJunctionGraph(
            south: twoForksSouth(withTheWayOff: true),
            north: TrailGraph(
                nodes: twoForkNodes.filter { [1, 2, 3, 4].contains($0.id) },
                edges: [
                    JunctionFixture.edge(way: 0, index: 1, from: 1, to: 2),
                    JunctionFixture.edge(way: 0, index: 2, from: 2, to: 3),
                    JunctionFixture.edge(way: 2, index: 0, from: 2, to: 4),
                ]
            ),
            boundaryLatitude: JunctionFixture.at(0, 0).latitude
        )
        let route = [
            JunctionFixture.at(0, -800), JunctionFixture.at(0, -400),
            JunctionFixture.at(0, 400), JunctionFixture.at(-140, 800),
        ].map(RouteCoordinate.init)
        return (graph, route)
    }

    private static let twoForkNodes = [
        TrailGraphNode(id: 0, coordinate: JunctionFixture.at(0, -800)),
        TrailGraphNode(id: 1, coordinate: JunctionFixture.at(0, -400)),
        TrailGraphNode(id: 2, coordinate: JunctionFixture.at(0, 400)),
        TrailGraphNode(id: 3, coordinate: JunctionFixture.at(-140, 800)),
        TrailGraphNode(id: 4, coordinate: JunctionFixture.at(140, 800)),
        TrailGraphNode(id: 5, coordinate: JunctionFixture.at(140, 0)),
    ]

    /// The southern region of ``twoForks()``: the stem as far as the second
    /// fork, and the way bearing off at the first unless it is gone, which
    /// takes the first fork with it.
    private static func twoForksSouth(withTheWayOff: Bool) -> TrailGraph {
        TrailGraph(
            nodes: twoForkNodes.filter { [0, 1, 2].contains($0.id) || withTheWayOff && $0.id == 5 },
            edges: [
                JunctionFixture.edge(way: 0, index: 0, from: 0, to: 1),
                JunctionFixture.edge(way: 0, index: 1, from: 1, to: 2),
            ] + (withTheWayOff ? [JunctionFixture.edge(way: 1, index: 0, from: 1, to: 5)] : [])
        )
    }

    private func startWalkingTheTwoForks(_ session: TrailWalkSession, route: [RouteCoordinate]) {
        let hike = Fixture.hike(in: context, title: "Two Forks", route: route)
        session.start(hike: hike, profile: RouteProfile(route: route))
    }

    /// ``twoForks()`` with only the first fork's region read. The first
    /// fork's distance has been said when the rest arrives, and the walk goes
    /// on to the second.
    @Test("what was said before the rest of the graph came is not said again, and the next fork is")
    func spokenCuesSurviveTheSecondRead() async {
        let (graph, route) = Self.twoForks()
        let session = walk()
        let guide = guide(for: session, graph: graph)
        startWalkingTheTwoForks(session, route: route)
        guide.toggle()
        await settleDelegateHop(until: "the first fork is found") { guide.isGuiding }
        #expect(guide.junctions.count == 1, "precondition: only the first fork's region was read")

        // 140 m short of the first fork, its distance said ten metres back.
        for north in stride(from: -800.0, through: -540, by: 5) {
            feed.send(JunctionFixture.at(0, north))
        }
        #expect(voice.sentences.dropFirst().count == 1)
        await graph.arrive()
        guide.downloadsDidChange()
        await settleDelegateHop(until: "the second fork is found") { guide.junctions.count == 2 }
        for north in stride(from: -535.0, through: 380, by: 5) {
            feed.send(JunctionFixture.at(0, north))
        }

        let warnings = Array(voice.sentences.dropFirst())
        #expect(warnings.count == 4, "\(warnings)")
        #expect(warnings.map { $0.hasPrefix("Keep left at the fork in ") } == [true, false, true, false])
    }

    /// ``twoForks()`` with only the first fork's region read, and that one
    /// gone by the time the second fork's comes: its offline map deleted, or
    /// its copy evicted, out of signal. What was found and said there stands.
    @Test("a fork found before is kept, with what was said of it, when the next read has lost its region")
    func forkFoundBeforeOutlivesItsRegion() async {
        let (graph, route) = Self.twoForks()
        let session = walk()
        let guide = guide(for: session, graph: graph)
        startWalkingTheTwoForks(session, route: route)
        guide.toggle()
        await settleDelegateHop(until: "the first fork is found") { guide.isGuiding }
        for north in stride(from: -800.0, through: -540, by: 5) {
            feed.send(JunctionFixture.at(0, north))
        }
        #expect(voice.sentences.dropFirst().count == 1, "precondition: the first fork's distance is said")

        await graph.changeSouth(to: nil)
        await graph.arrive()
        guide.downloadsDidChange()
        await settleDelegateHop(until: "the line is read again") { !guide.isReading }
        #expect(guide.junctions.count == 2, "the first fork stands beside the second")
        for north in stride(from: -535.0, through: 380, by: 5) {
            feed.send(JunctionFixture.at(0, north))
        }

        let warnings = Array(voice.sentences.dropFirst())
        #expect(warnings.count == 4, "\(warnings)")
        #expect(warnings.map { $0.hasPrefix("Keep left at the fork in ") } == [true, false, true, false])
    }

    /// ``twoForks()`` with only the first fork's region read, and that
    /// region read again holding no fork there: a newer build of its area.
    /// The second fork's region is still missing, and the first fork goes.
    @Test("a fork the next read no longer finds in a region it read afresh is let go, though another is missing")
    func forkGoneFromARegionReadAgainIsLetGo() async {
        let (graph, route) = Self.twoForks()
        let session = walk()
        let guide = guide(for: session, graph: graph)
        startWalkingTheTwoForks(session, route: route)
        guide.toggle()
        await settleDelegateHop(until: "the first fork is found") { guide.isGuiding }
        #expect(guide.junctions.count == 1, "precondition: only the first fork's region was read")

        await graph.changeSouth(to: Self.twoForksSouth(withTheWayOff: false))
        guide.downloadsDidChange()
        await settleDelegateHop(until: "the line is read again") { !guide.isReading }

        #expect(guide.junctions.isEmpty)
    }

    /// A fork 10 m inside the northern region, its stem coming up from the
    /// southern, which this read lacks. The line's point at the fork is in
    /// the region read, but the fork's ground is not all there, so what an
    /// earlier read found of it stands.
    @Test("a fork near the edge of a region the read lacks is kept, though the line there is in one it read")
    func forkBesideAMissingRegionIsKept() async throws {
        let graph = Self.forkWithItsArmsMissing(boundaryNorth: -10)
        await graph.arrive()
        await graph.changeSouth(to: nil)
        let line = RouteProfile(route: JunctionFixture.route)
        let earlier = TrailJunctionFinder.junctions(along: line, in: JunctionFixture.fork)
        #expect(earlier.count == 1, "precondition: the whole fork is a junction")
        let alone = try await TrailJunctionFinder.find(along: line, from: graph)
        #expect(alone.junctions.isEmpty, "precondition: the arms alone are one trail")

        let found = try await TrailJunctionFinder.find(along: line, from: graph, keeping: earlier)

        #expect(found.junctions == earlier)
        #expect(found.isPartial)
    }
}

// swiftlint:enable no_magic_numbers
