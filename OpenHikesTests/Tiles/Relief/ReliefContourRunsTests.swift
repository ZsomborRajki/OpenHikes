//
//  ReliefContourRunsTests.swift
//  OpenHikesTests
//
//  A tile's lines of equal height one by one, as whatever is written along
//  them needs them: each with the height it was traced at, and all of them in
//  one order, each in one direction, whenever the same ground is traced.
//  `ReliefContoursTests` has where the lines are.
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

    /// A dictionary hands its keys over in another order at each launch, so
    /// a closed line begun wherever the dictionary began it would begin
    /// somewhere else, or run the other way, at the next drawing, and what
    /// stands along it with it. It begins at the first side it crosses, as the
    /// cells' sides are read from the north-west: within a sample of its
    /// northernmost point. The cell west of that side is read before the one
    /// east of it.
    @Test("a closed line begins at its northern end, sets off westward, and is not closed by a point of its own")
    func closedRunsBeginInTheNorth() throws {
        let runs = ReliefContours.lines(of: Self.summit, every: 20, indexEvery: 5).runs.filter(\.isClosed)

        #expect(runs.count >= 5)
        for run in runs {
            let first = try #require(run.points.first)
            let northernmost = try #require(run.points.map(\.y).min())
            #expect(first.y - northernmost < 1)
            #expect(run.points[1].x < first.x)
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
        // Each runs right down the grid, so it begins on the northern edge,
        // and they come from the west.
        let starts = try atOneHeight.map { try #require($0.points.first) }
        #expect(starts.allSatisfy { $0.y == 0 })
        #expect(starts.map(\.x) == starts.map(\.x).sorted())
    }
}
