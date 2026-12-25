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

extension JunctionGuideTests {
    static let southRegion = TrailGraphRegion(zoom: 12, x: 1, y: 1)
    static let northRegion = TrailGraphRegion(zoom: 12, x: 1, y: 0)

    /// Two regions meeting along a line of latitude, a point on it in the
    /// northern one, which is out of signal until the suite has it come back.
    static func graph(
        south: TrailGraph,
        north: TrailGraph,
        boundaryLatitude: Double
    ) -> ScriptedTrailGraph {
        let (below, above) = (southRegion, northRegion)
        return ScriptedTrailGraph(graphs: [below: south, above: north], refused: [above]) { coordinate in
            coordinate.latitude < boundaryLatitude ? below : above
        }
    }

    /// ``JunctionFixture/fork`` with its stem in the southern region and both
    /// arms, the fork's node with them, in the northern: read alone, the
    /// stem is one trail, with no junction on it, and so are the arms.
    ///
    /// - Parameter boundaryNorth: how far north of the fork, in metres, the
    ///   regions meet; south of it, the fork is a few steps into the
    ///   northern region and its stem crosses into the southern.
    static func forkWithItsArmsMissing(boundaryNorth: Double = 0) -> ScriptedTrailGraph {
        let fork = JunctionFixture.fork
        return graph(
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

        graph.comeBack()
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
        let guide = guide(for: session, graph: ScriptedTrailGraph(oneTrail))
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

        graph.comeBack()
        guide.sceneDidBecomeActive()
        await settleDelegateHop(until: "the fork's region is read") { !guide.junctions.isEmpty }

        #expect(guide.junctions.map(\.towardsEnd) == [.keepLeft])
        #expect(feed.isRunning)
    }

    /// Two forks 800 m apart along one line: up a stem to a fork that keeps
    /// left of a way bearing off north-north-east, in the southern region, on
    /// to a second fork in the northern, and left again there.
    static func twoForks() -> ScriptedTrailGraph {
        graph(
            south: twoForksSouth(),
            north: twoForksNorth(),
            boundaryLatitude: JunctionFixture.at(0, 0).latitude
        )
    }

    static let twoForksRoute = [
        JunctionFixture.at(0, -800), JunctionFixture.at(0, -400),
        JunctionFixture.at(0, 400), JunctionFixture.at(-140, 800),
    ].map(RouteCoordinate.init)

    /// The nodes of ``twoForks()``, the first fork's moved `firstForkShift`
    /// metres north along the line, as a region read from another source
    /// moves a node by a few centimetres.
    private static func twoForkNodes(firstForkShift: Double) -> [TrailGraphNode] {
        [
            TrailGraphNode(id: 0, coordinate: JunctionFixture.at(0, -800)),
            TrailGraphNode(id: 1, coordinate: JunctionFixture.at(0, -400 + firstForkShift)),
            TrailGraphNode(id: 2, coordinate: JunctionFixture.at(0, 400)),
            TrailGraphNode(id: 3, coordinate: JunctionFixture.at(-140, 800)),
            TrailGraphNode(id: 4, coordinate: JunctionFixture.at(140, 800)),
            TrailGraphNode(id: 5, coordinate: JunctionFixture.at(140, 0)),
        ]
    }

    /// The southern region of ``twoForks()``: the stem as far as the second
    /// fork, and the way bearing off at the first unless it is gone, which
    /// takes the first fork with it.
    static func twoForksSouth(withTheWayOff: Bool = true, firstForkShift: Double = 0) -> TrailGraph {
        TrailGraph(
            nodes: twoForkNodes(firstForkShift: firstForkShift)
                .filter { [0, 1, 2].contains($0.id) || withTheWayOff && $0.id == 5 },
            edges: [
                JunctionFixture.edge(way: 0, index: 0, from: 0, to: 1),
                JunctionFixture.edge(way: 0, index: 1, from: 1, to: 2),
            ] + (withTheWayOff ? [JunctionFixture.edge(way: 1, index: 0, from: 1, to: 5)] : [])
        )
    }

    /// The northern region of ``twoForks()``: the second fork and the way
    /// back to the first.
    static func twoForksNorth(firstForkShift: Double = 0) -> TrailGraph {
        TrailGraph(
            nodes: twoForkNodes(firstForkShift: firstForkShift).filter { [1, 2, 3, 4].contains($0.id) },
            edges: [
                JunctionFixture.edge(way: 0, index: 1, from: 1, to: 2),
                JunctionFixture.edge(way: 0, index: 2, from: 2, to: 3),
                JunctionFixture.edge(way: 2, index: 0, from: 2, to: 4),
            ]
        )
    }

    func startWalkingTheTwoForks(_ session: TrailWalkSession) {
        let hike = Fixture.hike(in: context, title: "Two Forks", route: Self.twoForksRoute)
        session.start(hike: hike, profile: RouteProfile(route: Self.twoForksRoute))
    }

    /// ``twoForks()`` with only the first fork's region read. The first
    /// fork's distance has been said when the rest arrives, and the walk goes
    /// on to the second.
    @Test("what was said before the rest of the graph came is not said again, and the next fork is")
    func spokenCuesSurviveTheSecondRead() async {
        let graph = Self.twoForks()
        let session = walk()
        let guide = guide(for: session, graph: graph)
        startWalkingTheTwoForks(session)
        guide.toggle()
        await settleDelegateHop(until: "the first fork is found") { guide.isGuiding }
        #expect(guide.junctions.count == 1, "precondition: only the first fork's region was read")

        // 140 m short of the first fork, its distance said ten metres back.
        for north in stride(from: -800.0, through: -540, by: 5) {
            feed.send(JunctionFixture.at(0, north))
        }
        #expect(voice.sentences.dropFirst().count == 1)
        graph.comeBack()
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
        let graph = Self.twoForks()
        let session = walk()
        let guide = guide(for: session, graph: graph)
        startWalkingTheTwoForks(session)
        guide.toggle()
        await settleDelegateHop(until: "the first fork is found") { guide.isGuiding }
        for north in stride(from: -800.0, through: -540, by: 5) {
            feed.send(JunctionFixture.at(0, north))
        }
        #expect(voice.sentences.dropFirst().count == 1, "precondition: the first fork's distance is said")

        graph.comeBack()
        graph.lose(Self.southRegion)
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
        let graph = Self.twoForks()
        let session = walk()
        let guide = guide(for: session, graph: graph)
        startWalkingTheTwoForks(session)
        guide.toggle()
        await settleDelegateHop(until: "the first fork is found") { guide.isGuiding }
        #expect(guide.junctions.count == 1, "precondition: only the first fork's region was read")

        graph.hold(Self.twoForksSouth(withTheWayOff: false), in: Self.southRegion)
        guide.downloadsDidChange()
        await settleDelegateHop(until: "the line is read again") { !guide.isReading }

        #expect(guide.junctions.isEmpty)
        #expect(!feed.isRunning, "a line with nothing to say keeps no feed")
    }

    /// A fork 10 m inside the northern region, its stem coming up from the
    /// southern, which this read lacks. The line's point at the fork is in
    /// the region read, but the fork's ground is not all there, so what an
    /// earlier read found of it stands.
    @Test("a fork near the edge of a region the read lacks is kept, though the line there is in one it read")
    func forkBesideAMissingRegionIsKept() async throws {
        let graph = Self.forkWithItsArmsMissing(boundaryNorth: -10)
        graph.comeBack()
        graph.lose(Self.southRegion)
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
