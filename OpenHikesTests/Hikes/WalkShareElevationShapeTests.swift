//
//  WalkShareElevationShapeTests.swift
//  OpenHikesTests
//
//  The trail's heights as the share card draws them: fitted into a unit box
//  with the high point at the top, cut at a pause, with the stretches the
//  walk covered as shares of the trail's length, and the ground under each
//  run filled down to the box's floor.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftUI
import Testing

@Suite("Walk share elevation shape")
struct WalkShareElevationShapeTests {
    /// A trail along the equator, one point every hundredth of a degree,
    /// with these heights.
    private static func profile(_ heights: [Double], pausedAt pause: Int? = nil) -> RouteProfile {
        RouteProfile(route: heights.enumerated().map { index, height in
            RouteCoordinate(
                latitude: 0,
                longitude: Double(index) * 0.01,
                elevation: height,
                boundary: index == pause ? .paused : nil
            )
        })
    }

    private static func shape(
        _ profile: RouteProfile,
        walked: [ClosedRange<Double>] = []
    ) -> WalkShareElevationShape {
        WalkShareElevationShape(
            samples: profile.samples,
            lengthMeters: profile.totalDistanceMeters,
            walked: walked
        )
    }

    @Test("the high point is the top of the box and the low point the bottom")
    func spansTheBox() throws {
        let shape = Self.shape(Self.profile([500, 900, 700]))
        let line = try #require(shape.profile.first)

        try #require(shape.profile.count == 1 && line.count == 3)
        #expect(line[0] == CGPoint(x: 0, y: 1))
        #expect(line[1].y == 0, "the summit")
        #expect(line[1].x.isApproximatelyEqual(to: 0.5, absoluteTolerance: 1e-6))
        #expect(line[2].x.isApproximatelyEqual(to: 1, absoluteTolerance: 1e-9))
        #expect(line[2].y.isApproximatelyEqual(to: 0.5, absoluteTolerance: 1e-9))
    }

    @Test("ground that is all but level is drawn level, not stretched to the box")
    func nearLevelGroundStaysLevel() throws {
        let shape = Self.shape(Self.profile([500, 502, 500]))
        let line = try #require(shape.profile.first)

        let relief = WalkShareElevationShape.minimumReliefMeters
        #expect(line.map(\.y).allSatisfy { abs($0 - 0.5) <= 1 / relief + 1e-9 })
    }

    @Test("a trail with no heights, or with one, draws nothing")
    func nothingToDraw() {
        let flatRoute = RouteProfile(route: [
            RouteCoordinate(latitude: 0, longitude: 0),
            RouteCoordinate(latitude: 0, longitude: 0.01),
        ])

        #expect(Self.shape(flatRoute).isEmpty)
        #expect(WalkShareElevationShape(samples: [], lengthMeters: 1000, walked: []).isEmpty)
        #expect(Self.shape(Self.profile([500])).isEmpty)
    }

    @Test("nothing is drawn across a pause")
    func cutAtAPause() {
        // The third point is where the walk resumed.
        let shape = Self.shape(Self.profile([500, 600, 700, 800], pausedAt: 2))

        #expect(shape.profile.count == 2)
        #expect(shape.profile.allSatisfy { $0.count == 2 })
    }

    @Test("the covered stretches are shares of the trail's length, and none is left empty")
    func walkedAsShares() {
        let profile = Self.profile([500, 900, 700])
        let length = profile.totalDistanceMeters
        let shape = Self.shape(profile, walked: [0...length / 4, length / 2...length * 2, 300...300])

        #expect(shape.walked.count == 2, "a stretch of no length is none")
        #expect(shape.walked[0].lowerBound == 0)
        #expect(shape.walked[0].upperBound.isApproximatelyEqual(to: 0.25, absoluteTolerance: 1e-9))
        #expect(shape.walked[1].lowerBound.isApproximatelyEqual(to: 0.5, absoluteTolerance: 1e-9))
        #expect(shape.walked[1].upperBound == 1, "held to the trail's end")
    }

    /// The fill under a level run was a triangle: a move to the floor before
    /// the run's points began a shape of its own, and the close went from
    /// the floor under the last point straight back up to the first.
    @Test("the ground under each run is filled down to the floor, level or not, and not between runs")
    func groundReachesTheFloor() {
        let level = [CGPoint(x: 10, y: 20), CGPoint(x: 50, y: 20), CGPoint(x: 90, y: 20)]
        let climb = [CGPoint(x: 110, y: 40), CGPoint(x: 150, y: 10)]
        let ground = WalkShareElevationBox.ground(under: [level, climb], floor: 60)

        for spot in [CGPoint(x: 12, y: 58), CGPoint(x: 50, y: 40), CGPoint(x: 88, y: 58), CGPoint(x: 112, y: 58)] {
            #expect(ground.contains(spot), "filled at \(spot)")
        }
        #expect(!ground.contains(CGPoint(x: 50, y: 15)), "nothing above the line")
        #expect(!ground.contains(CGPoint(x: 100, y: 58)), "nothing in the pause between runs")
    }
}
