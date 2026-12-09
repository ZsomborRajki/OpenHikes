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
/// always answers, and the northern one refuses as ground with no signal and
/// nothing downloaded does, until the suite says it has arrived.
///
/// What a region it refused leaves behind is nothing: a stub that answered
/// ``cachedGraph(covering:)`` for it after a failed prefetch would hand the
/// guide the whole graph on its first read.
private actor HalfReadJunctionGraph: TrailGraphProviding {
    private static let south = TrailGraphRegion(zoom: 12, x: 1, y: 1)
    private static let north = TrailGraphRegion(zoom: 12, x: 1, y: 0)

    private let boundaryLatitude: Double
    private let graphs: [TrailGraphRegion: TrailGraph]
    private var hasArrived = false

    /// - Parameter boundaryLatitude: where the regions meet; a point on it
    ///   is in the northern one.
    init(south: TrailGraph, north: TrailGraph, boundaryLatitude: Double) {
        self.boundaryLatitude = boundaryLatitude
        graphs = [Self.south: south, Self.north: north]
    }

    /// The northern region comes down.
    func arrive() { hasArrived = true }

    nonisolated func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
        coordinate.latitude < boundaryLatitude ? Self.south : Self.north
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) throws {
        guard region(containing: coordinate) == Self.north, !hasArrived else { return }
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
            .filter { $0 == Self.south || hasArrived }
            .sorted { $0.y > $1.y }
    }
}

extension JunctionGuideTests {
    /// ``JunctionFixture/fork`` with its stem in the southern region and both
    /// arms, the fork's node with them, in the northern: read alone, the
    /// stem is one trail, with no junction on it.
    private static func forkWithItsArmsMissing() -> HalfReadJunctionGraph {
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
            boundaryLatitude: JunctionFixture.at(0, 0).latitude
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

    /// Two forks 800 m apart along one line, the second in a region the
    /// first read did not have. The first fork's distance has been said when
    /// the rest arrives, and the walk goes on to the second.
    @Test("what was said before the rest of the graph came is not said again, and the next fork is")
    func spokenCuesSurviveTheSecondRead() async {
        // Up a stem to a fork that keeps left of a way bearing off
        // north-north-east, on to a second fork, and left again there.
        let nodes = [
            TrailGraphNode(id: 0, coordinate: JunctionFixture.at(0, -800)),
            TrailGraphNode(id: 1, coordinate: JunctionFixture.at(0, -400)),
            TrailGraphNode(id: 2, coordinate: JunctionFixture.at(0, 400)),
            TrailGraphNode(id: 3, coordinate: JunctionFixture.at(-140, 800)),
            TrailGraphNode(id: 4, coordinate: JunctionFixture.at(140, 800)),
            TrailGraphNode(id: 5, coordinate: JunctionFixture.at(140, 0)),
        ]
        let graph = HalfReadJunctionGraph(
            south: TrailGraph(
                nodes: nodes.filter { [0, 1, 2, 5].contains($0.id) },
                edges: [
                    JunctionFixture.edge(way: 0, index: 0, from: 0, to: 1),
                    JunctionFixture.edge(way: 0, index: 1, from: 1, to: 2),
                    JunctionFixture.edge(way: 1, index: 0, from: 1, to: 5),
                ]
            ),
            north: TrailGraph(
                nodes: nodes.filter { [1, 2, 3, 4].contains($0.id) },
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
        let session = walk()
        let guide = guide(for: session, graph: graph)
        let hike = Fixture.hike(in: context, title: "Two Forks", route: route)
        session.start(hike: hike, profile: RouteProfile(route: route))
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
}

// swiftlint:enable no_magic_numbers
