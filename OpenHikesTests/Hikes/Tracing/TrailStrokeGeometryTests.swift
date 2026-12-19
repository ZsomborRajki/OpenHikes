//
//  TrailStrokeGeometryTests.swift
//  OpenHikesTests
//
//  The arithmetic every reader of a drawn line shares: spots along it,
//  stretches of it, and the points that keep its shape.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail stroke geometry")
struct TrailStrokeGeometryTests {
    private typealias Ground = TrailStrokeGround

    /// A kilometre due north, as its two ends.
    private static let south = Ground.onRidge(47.7000)
    private static let north = Ground.onRidge(47.7000 + 1000 / RouteGeometry.metersPerDegreeLatitude)

    @Test("a stroke's reach is never narrower than a mapped path's own error")
    func reachHasAFloor() {
        #expect(TrailStroke([Self.south, Self.north], reachMeters: 3).reachMeters == TrailStroke.minimumReachMeters)
        #expect(TrailStroke([Self.south, Self.north], reachMeters: .nan).reachMeters == TrailStroke.minimumReachMeters)
        #expect(TrailStroke([Self.south, Self.north], reachMeters: 120).reachMeters == 120)
    }

    @Test("a stroke drawn too wide to tell paths apart does not follow them")
    func wideStrokeFollowsNoPaths() {
        #expect(TrailStroke([Self.south, Self.north], reachMeters: 400).followsPaths)
        #expect(!TrailStroke([Self.south, Self.north], reachMeters: 401).followsPaths)
    }

    @Test("a touch that barely moved is no line")
    func slipIsNoLine() {
        let slipped = Ground.onRidge(47.7000, eastMeters: 10)
        #expect(!TrailStroke([Self.south, slipped], reachMeters: 40).isALine)
        #expect(!TrailStroke([Self.south], reachMeters: 40).isALine)
        #expect(TrailStroke([Self.south, Self.north], reachMeters: 40).isALine)
    }

    @Test("a line is sampled evenly, its two ends kept")
    func resamplesEvenly() {
        let spots = TrailStrokeGeometry.resampled([Self.south, Self.north], every: 100, limit: 240)

        #expect(spots.count == 11)
        #expect(spots.first?.latitude == Self.south.latitude)
        #expect(spots.last?.latitude == Self.north.latitude)
        for (from, to) in zip(spots, spots.dropFirst()) {
            let gap = RouteGeometry.distanceMeters(from: from, to: to)
            #expect(gap.isApproximatelyEqual(to: 100, absoluteTolerance: 0.5))
        }
    }

    @Test("a line too long for its samples is sampled further apart")
    func resamplingHasALimit() {
        let spots = TrailStrokeGeometry.resampled([Self.south, Self.north], every: 10, limit: 21)

        #expect(spots.count == 21)
        #expect(spots.last?.latitude == Self.north.latitude)
    }

    @Test("simplifying keeps the corners and drops the wobble")
    func simplifiesToTheCorners() {
        let corner = Ground.onRidge(47.7050, eastMeters: 600)
        let wobble = [
            Self.south,
            Ground.onRidge(47.7020, eastMeters: 245),
            corner,
            Ground.onRidge(47.7070, eastMeters: 340),
            Self.north,
        ]

        let kept = TrailStrokeGeometry.simplified(wobble, tolerance: 40)

        #expect(kept.map(\.latitude) == [Self.south.latitude, corner.latitude, Self.north.latitude])
    }

    @Test("simplifying to a limit widens until the line fits")
    func simplifiesToALimit() {
        let zigzag = (0...30).map { step in
            Ground.onRidge(47.7000 + Double(step) * 0.001, eastMeters: step.isMultiple(of: 2) ? 0 : 300)
        }

        let kept = TrailStrokeGeometry.simplified(zigzag, tolerance: 20, limit: 6)

        #expect(kept.count <= 6)
        #expect(kept.first?.latitude == zigzag.first?.latitude)
        #expect(kept.last?.latitude == zigzag.last?.latitude)
    }

    @Test("two stretches cut at one distance share the point they meet at")
    func stretchesShareTheirJoint() {
        let line = TrailStrokeLine([Self.south, Ground.onRidge(47.7040), Self.north].map(RouteCoordinate.init))
        let cut = line.lengthMeters * 0.37

        let before = line.stretch(from: 0, to: cut)
        let after = line.stretch(from: cut, to: line.lengthMeters)

        #expect(before.last == after.first)
        #expect(before.first == RouteCoordinate(Self.south))
        #expect(after.last == RouteCoordinate(Self.north))
        #expect((before.lengthMeters + after.lengthMeters).isApproximatelyEqual(
            to: line.lengthMeters,
            absoluteTolerance: 0.01
        ))
        // The line's own point between the two cuts is in the stretch it
        // belongs to, once.
        #expect(after.count { $0 == RouteCoordinate(Ground.onRidge(47.7040)) } == 1)
    }
}
