//
//  ReliefContourRunsTests.swift
//  OpenHikesTests
//
//  A tile's lines of equal height one by one, as whatever is written along
//  them needs them: each with the height it was traced at, the higher
//  ground on its left, and all of them in one order whenever the same
//  ground is traced. `ReliefContoursTests` has where the lines are.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Relief contour runs")
struct ReliefContourRunsTests {
    /// Ground falling ten metres a row southward from 1,003 m at row 0.
    private static let hillside = ReliefFixture.heights { _, row in 1003 - Float(row) * 10 }

    /// A cone a little over a kilometre high, ten metres lower a sample out
    /// from the middle of the grid. No sample of it is at a line's own
    /// height, where a line's crossings of the sides that meet at the
    /// sample would all be one point.
    private static let summit = ReliefFixture.heights { column, row in
        let across = Float(column - 20)
        let down = Float(row - 20)
        return 1003 - (across * across + down * down).squareRoot() * 10
    }

    /// Twice the area a closed run goes round, by the shoelace rule: below
    /// zero where it goes round against the clock as the picture is seen,
    /// its rows running down, which is with its inside on its left.
    private static func turning(of points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { sum, side in
            sum + side.0.x * side.1.y - side.1.x * side.0.y
        }
    }

    private static func subpaths(of path: CGPath) -> Int {
        var count = 0
        path.applyWithBlock { element in
            if element.pointee.type == .moveToPoint { count += 1 }
        }
        return count
    }

    @Test("each line keeps the height it was traced at, the lowest first, and says whether it is a heavier one")
    func runsKeepTheirHeights() {
        let lines = ReliefContours.lines(of: Self.hillside, every: 50, indexEvery: 5)

        // The forty rows fall from 1,003 m to 613 m.
        #expect(lines.runs.map(\.height) == [650, 700, 750, 800, 850, 900, 950, 1000])
        #expect(lines.runs.filter(\.isIndex).map(\.height) == [750, 1000], "each a fifth line from the sea")
        #expect(lines.runs.allSatisfy { !$0.isClosed })
    }

    @Test("lines traced in feet are at whole forties of feet, and the heavier ones at whole two hundreds")
    func runsInFeet() throws {
        let interval = try #require(ReliefContours.Look.light.interval(atZoom: 15, in: .feet))
        let foot = ReliefContours.Unit.feet.meters

        let runs = ReliefContours.lines(of: Self.hillside, every: interval.every, indexEvery: interval.index).runs

        // The forty rows fall from 1,003 m to 613 m: 3,291 ft to 2,011 ft.
        #expect(runs.count == 32)
        for run in runs {
            let feet = run.height / foot
            #expect(feet.isApproximatelyEqual(to: feet.rounded(), absoluteTolerance: 1e-6))
            #expect(Int(feet.rounded()).isMultiple(of: 40))
            #expect(run.isIndex == Int(feet.rounded()).isMultiple(of: 200), "\(feet)")
        }
    }

    @Test("the paths hold the lines the runs are, and no others")
    func pathsAndRunsAgree() {
        for heights in [Self.hillside, Self.summit] {
            let lines = ReliefContours.lines(of: heights, every: 20, indexEvery: 5)
            #expect(Self.subpaths(of: lines.index) == lines.runs.filter(\.isIndex).count)
            #expect(Self.subpaths(of: lines.plain) == lines.runs.filter { !$0.isIndex }.count)
            #expect(!lines.runs.isEmpty)
        }
    }

    @Test("a line runs with the higher ground on its left, whichever way the ground falls")
    func higherGroundIsOnTheLeft() throws {
        let northward = ReliefFixture.heights { _, row in 613 + Float(row) * 10 }
        let westward = ReliefFixture.heights { column, _ in 613 + Float(column) * 10 }

        // From a run's first point to its last.
        func course(of run: ReliefContours.Run) throws -> CGVector {
            let first = try #require(run.points.first)
            let last = try #require(run.points.last)
            return CGVector(dx: last.x - first.x, dy: last.y - first.y)
        }

        // Higher to the north: eastward, with the north on the left.
        for run in ReliefContours.lines(of: Self.hillside, every: 50, indexEvery: 5).runs {
            #expect(try course(of: run).dx > 0)
        }
        // Higher to the south: westward.
        for run in ReliefContours.lines(of: northward, every: 50, indexEvery: 5).runs {
            #expect(try course(of: run).dx < 0)
        }
        // Higher to the east: southward, down the picture.
        for run in ReliefContours.lines(of: westward, every: 50, indexEvery: 5).runs {
            #expect(try course(of: run).dy > 0)
        }
    }

    @Test("a line round a summit goes round it with the summit on its left, and round a hollow the other way")
    func closedRunsTurnWithTheGround() {
        let hollow = ReliefFixture.heights { column, row in
            let across = Float(column - 20)
            let down = Float(row - 20)
            return 603 + (across * across + down * down).squareRoot() * 10
        }

        let round = ReliefContours.lines(of: Self.summit, every: 20, indexEvery: 5).runs.filter(\.isClosed)
        let within = ReliefContours.lines(of: hollow, every: 20, indexEvery: 5).runs.filter(\.isClosed)

        #expect(round.count >= 5 && within.count >= 5)
        #expect(round.allSatisfy { Self.turning(of: $0.points) < 0 })
        #expect(within.allSatisfy { Self.turning(of: $0.points) > 0 })
    }

    /// A dictionary hands its keys over in another order at each launch, so
    /// a closed line begun wherever the dictionary began it would begin
    /// somewhere else at the next drawing, and what stands along it with it.
    /// It begins at the first side it crosses, as the cells' sides are read
    /// from the north-west: within a sample of its northernmost point.
    @Test("a closed line begins at its northern end, and is not closed by a point of its own")
    func closedRunsBeginInTheNorth() throws {
        let runs = ReliefContours.lines(of: Self.summit, every: 20, indexEvery: 5).runs.filter(\.isClosed)

        #expect(runs.count >= 5)
        for run in runs {
            let first = try #require(run.points.first)
            let northernmost = try #require(run.points.map(\.y).min())
            #expect(first.y - northernmost < 1)
            #expect(run.points.last != first)
        }
    }

    @Test("lines of one height come in one order: the open ones from the north-west, then the closed")
    func runsOfOneHeightAreOrdered() throws {
        // Two ridges side by side, running north to south: the lines down
        // the outer slopes leave the grid, and those in the trough between
        // do too, so each height has several open lines.
        let ridges = ReliefFixture.heights { column, _ in
            900 - abs(Float(column % 20) - 10) * 20
        }
        let twice = (0..<2).map { _ in ReliefContours.lines(of: ridges, every: 50, indexEvery: 5).runs }
        let runs = twice[0]

        #expect(runs == twice[1])
        #expect(runs.map(\.height) == runs.map(\.height).sorted())
        let atOneHeight = runs.filter { $0.height == 800 }
        #expect(atOneHeight.count > 2)
        // Each begins on the grid's northern or southern edge, and those
        // that begin in the north come from the west.
        let northern = atOneHeight.filter { run in run.points.contains { $0.y == 0 } }
        #expect(northern.count == atOneHeight.count)
        let columns = try atOneHeight.map { run in
            try #require(run.points.first { $0.y == 0 }).x
        }
        #expect(columns == columns.sorted())
    }
}
