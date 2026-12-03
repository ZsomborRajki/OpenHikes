//
//  ReliefContoursTests.swift
//  OpenHikesTests
//
//  The lines along which a tile's ground is at one height. A line is read
//  for where it is, so the suite puts the ground where the answer is known:
//  a slope that is a plane, whose lines are straight and evenly spaced, a
//  cone, whose lines close on themselves, and level ground, which has none.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Relief contours")
struct ReliefContoursTests {
    /// What a path holds: each run's points, and whether it closes.
    private struct Run {
        var points: [CGPoint] = []
        var isClosed = false
    }

    private static func runs(of path: CGPath) -> [Run] {
        var runs: [Run] = []
        path.applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint:
                runs.append(Run(points: [element.pointee.points[0]]))
            case .addLineToPoint:
                runs[runs.count - 1].points.append(element.pointee.points[0])
            case .closeSubpath:
                runs[runs.count - 1].isClosed = true
            default:
                break
            }
        }
        return runs
    }

    /// Ground falling ten metres a row southward from 1,003 m at row 0.
    private static let hillside = ReliefFixture.heights { _, row in 1003 - Float(row) * 10 }

    @Test("a slope that is a plane has a straight line every so many metres, each right across the grid")
    func planeHasEvenLines() {
        let lines = ReliefContours.lines(of: Self.hillside, every: 50, indexEvery: 5)
        let plain = Self.runs(of: lines.plain)
        let index = Self.runs(of: lines.index)
        let heights = Self.hillside

        // The forty rows fall from 1,003 m to 613 m: a line at 1,000, 950 …
        // 650, of which 1,000 and 750 are each a fifth line from the sea.
        let plainRows = plain.map { $0.points[0].y }.sorted()
        let indexRows = index.map { $0.points[0].y }.sorted()
        #expect(Self.agree(plainRows, [5.3, 10.3, 15.3, 20.3, 30.3, 35.3]))
        #expect(Self.agree(indexRows, [0.3, 25.3]))
        for run in plain + index {
            #expect(!run.isClosed)
            let columns = run.points.map(\.x)
            // The fixture's margin is narrower than the cells traced beyond
            // a tile's edge, so a line runs the grid's whole width.
            #expect(columns.min() == 0 && columns.max() == CGFloat(heights.width - 1))
            #expect(Self.agree(run.points.map(\.y), [CGFloat](repeating: run.points[0].y, count: run.points.count)))
        }
    }

    private static func agree(_ rows: [CGFloat], _ expected: [CGFloat]) -> Bool {
        rows.count == expected.count
            && zip(rows, expected).allSatisfy { $0.isApproximatelyEqual(to: $1, absoluteTolerance: 0.001) }
    }

    @Test("a tile's lines are traced a few cells beyond its edges, and no further")
    func tracedBeyondTheEdges() {
        let heights = ReliefFixture.heights(side: 16, margin: 12) { _, row in 1003 - Float(row) * 10 }
        let lines = ReliefContours.lines(of: heights, every: 50, indexEvery: 5)
        let points = (Self.runs(of: lines.plain) + Self.runs(of: lines.index)).flatMap(\.points)
        let first = CGFloat(heights.margin - 1 - ReliefContours.overlap)
        let last = CGFloat(heights.margin + heights.side + ReliefContours.overlap)
        #expect(points.map(\.x).min() == first && points.map(\.x).max() == last)
        #expect(points.allSatisfy { (first...last).contains($0.y) })
        #expect(ReliefContours.overlap * 2 >= ReliefContours.shortestLoop, "wider than any ring left out")
    }

    @Test("a line is where the ground reaches its height, between the two samples either side")
    func lineIsBetweenItsSamples() {
        // 1,000 m at row 0 and seven metres less a row: 980 m is 20 m down,
        // most of the way from the second row to the third.
        let heights = ReliefFixture.heights { _, row in 1000 - Float(row) * 7 }
        let lines = ReliefContours.lines(of: heights, every: 35, indexEvery: 1000)
        let rows = Self.runs(of: lines.plain).map { $0.points[0].y }.sorted()
        // Typed apart from the `#expect`: inferred as `[CGFloat]` inside it,
        // the three quotients ran Swift 6.4.2's type checker out of time.
        let expected: [CGFloat] = [20.0 / 7, 55.0 / 7, 90.0 / 7]
        #expect(Self.agree(Array(rows.prefix(3)), expected))
    }

    @Test("round a summit a line closes on itself")
    func summitHasClosedLines() {
        let heights = ReliefFixture.heights { column, row in
            let across = Float(column - 20)
            let down = Float(row - 20)
            return 1000 - (across * across + down * down).squareRoot() * 10
        }
        let lines = ReliefContours.lines(of: heights, every: 20, indexEvery: 5)
        let runs = Self.runs(of: lines.plain) + Self.runs(of: lines.index)
        let closed = runs.filter(\.isClosed)

        #expect(closed.count >= 5)
        for run in closed {
            // Every point of a ring is as far from the summit as its height says.
            let radii = run.points.map { hypot($0.x - 20, $0.y - 20) }
            let spread = (radii.max() ?? 0) - (radii.min() ?? 0)
            #expect(spread < 0.5, "a circle, to within a sample's straight chord")
        }
        let index = Self.runs(of: lines.index)
        #expect(index.contains { run in
            run.points.allSatisfy { hypot($0.x - 20, $0.y - 20).isApproximatelyEqual(to: 10, absoluteTolerance: 0.3) }
        }, "900 m, every fifth line, ten samples out")
    }

    @Test("a bump a few samples round is noise, and is left out")
    func crumbsAreLeftOut() {
        // Level ground just under a line, and one sample just over it.
        let bump = ReliefFixture.heights { column, row in column == 20 && row == 20 ? 101 : 99 }
        let lines = ReliefContours.lines(of: bump, every: 100, indexEvery: 5)
        #expect(Self.runs(of: lines.plain).isEmpty && Self.runs(of: lines.index).isEmpty)
        #expect(ReliefContours.shortestLoop > 4, "the ring round one sample crosses four sides")
    }

    @Test("level ground has no lines, even at a line's own height")
    func levelGroundHasNone() {
        for level: Float in [640, 700] {
            let lines = ReliefContours.lines(of: ReliefFixture.heights { _, _ in level }, every: 100, indexEvery: 5)
            #expect(lines.plain.isEmpty && lines.index.isEmpty)
        }
    }

    @Test("no line is drawn through ground with no height")
    func unknownGroundHasNone() {
        let heights = ReliefFixture.heights { column, row in
            (18...22).contains(column) ? .nan : 1000 - Float(row) * 10
        }
        let lines = ReliefContours.lines(of: heights, every: 50, indexEvery: 5)
        let points = (Self.runs(of: lines.plain) + Self.runs(of: lines.index)).flatMap(\.points)
        #expect(!points.isEmpty)
        #expect(points.allSatisfy { !(17.0...23.0).contains($0.x) || $0.x == 17 || $0.x == 23 })
    }

    @Test("two tiles side by side trace a line to the same place on their edge")
    func neighborsMeetAtTheirEdge() throws {
        let rugged: (Double, Double) -> Double = { latitude, longitude in
            1500 + 600 * sin(latitude * 900) * cos(longitude * 700)
        }
        let west = ReliefFixture.alps
        let east = VectorTileAddress(z: west.z, x: west.x + 1, y: west.y)
        let left = try #require(ReliefHeights(tile: west, squares: ReliefFixture.squares(under: west, height: rugged)))
        let right = try #require(ReliefHeights(tile: east, squares: ReliefFixture.squares(under: east, height: rugged)))
        // Where the lines cross the column of samples just inside the west
        // tile's east edge, which is the column just outside the east tile's
        // west edge.
        let mine = Self.crossings(of: left, atColumn: left.margin + left.side - 1)
        let theirs = Self.crossings(of: right, atColumn: right.margin - 1)

        #expect(mine.count > 10)
        #expect(mine.count == theirs.count)
        #expect(zip(mine, theirs).allSatisfy { $0.isApproximatelyEqual(to: $1, absoluteTolerance: 0.01) })
    }

    /// The 50th parallel runs through the upper of these two tiles, so
    /// their middles are in different bands of Copernicus' posts
    /// (`ReliefHeightsTests`): smoothed by the tile's middle rather than by
    /// the row, the two traced lines that stopped at their shared edge.
    @Test("two tiles one above the other, in different bands of posts, trace a line to the same place on their edge")
    func neighborsMeetAcrossAChangeOfBand() throws {
        let ridge: (Double, Double) -> Double = { latitude, longitude in
            1200 + 500 * cos(longitude * 1500) + 80 * sin(latitude * 2000)
        }
        let north = VectorTileAddress(z: 14, x: 9056, y: 5556)
        let south = VectorTileAddress(z: 14, x: 9056, y: 5557)
        let above = ReliefFixture.squares(under: north, height: ridge)
        let below = ReliefFixture.squares(under: south, height: ridge)
        let upper = try #require(ReliefHeights(tile: north, squares: above))
        let lower = try #require(ReliefHeights(tile: south, squares: below))
        // Where the lines cross the row of samples just inside the upper
        // tile's south edge, which is the row just outside the lower tile's
        // north edge, in each tile's own columns.
        let mine = Self.crossings(of: upper, atRow: upper.margin + upper.side - 1).map { $0 - CGFloat(upper.margin) }
        let theirs = Self.crossings(of: lower, atRow: lower.margin - 1).map { $0 - CGFloat(lower.margin) }

        #expect(mine.count > 10)
        #expect(mine.count == theirs.count)
        #expect(zip(mine, theirs).allSatisfy { $0.isApproximatelyEqual(to: $1, absoluteTolerance: 0.01) })
    }

    /// The columns at which the lines of `heights` cross the row of samples
    /// `row`, least first.
    private static func crossings(of heights: ReliefHeights, atRow row: Int) -> [CGFloat] {
        let lines = ReliefContours.lines(of: heights, every: 50, indexEvery: 5)
        return (runs(of: lines.plain) + runs(of: lines.index))
            .flatMap(\.points)
            .filter { $0.y == CGFloat(row) }
            .map(\.x)
            .sorted()
    }

    /// The rows at which the lines of `heights` cross the column of samples
    /// `column`, least first.
    private static func crossings(of heights: ReliefHeights, atColumn column: Int) -> [CGFloat] {
        let lines = ReliefContours.lines(of: heights, every: 50, indexEvery: 5)
        return (runs(of: lines.plain) + runs(of: lines.index))
            .flatMap(\.points)
            .filter { $0.x == CGFloat(column) }
            .map(\.y)
            .sorted()
    }

    @Test("lines are drawn from zoom 12, closer together the closer the tile")
    func intervalsByZoom() {
        let look = ReliefContours.Look.light
        #expect(look.interval(atZoom: 11) == nil)
        #expect(look.interval(atZoom: 12)?.every == 100)
        #expect(look.interval(atZoom: 13)?.every == 50)
        #expect(look.interval(atZoom: 14)?.every == 20)
        #expect(look.interval(atZoom: 15)?.every == 10 && look.interval(atZoom: 19)?.every == 10)
        for zoom in 12...19 {
            let interval = look.interval(atZoom: zoom)
            #expect((interval?.index ?? 0) > 1, "some lines are heavier than the rest")
        }
        #expect(look.index.width.value(at: 14) > look.plain.width.value(at: 14))
    }

    @Test("the dark map's lines are the light map's, laid fainter")
    func darkLook() {
        let (light, dark) = (ReliefContours.Look.light, ReliefContours.Look.dark)
        for zoom in 11...19 {
            #expect(dark.interval(atZoom: zoom)?.every == light.interval(atZoom: zoom)?.every, "at \(zoom)")
            #expect(dark.plain.width.value(at: zoom) == light.plain.width.value(at: zoom), "at \(zoom)")
            #expect(dark.index.width.value(at: zoom) == light.index.width.value(at: zoom), "at \(zoom)")
        }
        #expect(dark.plain.color == light.plain.color && dark.index.color == light.index.color, "the style's brown")
        #expect(dark.plain.alpha < light.plain.alpha && dark.index.alpha < light.index.alpha)
        #expect(dark.index.alpha > dark.plain.alpha, "a heavier line is still the stronger")
    }

    @Test("for a reader in feet the lines are every so many feet, near the metres' steps, every fifth a round figure")
    func intervalsInFeet() throws {
        let look = ReliefContours.Look.light
        let foot = ReliefContours.Unit.feet.meters

        #expect(foot.isApproximatelyEqual(to: 0.3048, absoluteTolerance: 1e-12))
        #expect(look.interval(atZoom: 11, in: .feet) == nil)
        let steps = [(12, 400.0, 2000.0), (13, 200, 1000), (14, 80, 400), (15, 40, 200), (19, 40, 200)]
        for (zoom, feet, heavier) in steps {
            let interval = try #require(look.interval(atZoom: zoom, in: .feet))
            let metric = try #require(look.interval(atZoom: zoom))
            let heavierFeet = interval.every * Double(interval.index) / foot
            #expect((interval.every / foot).isApproximatelyEqual(to: feet, absoluteTolerance: 1e-9), "at \(zoom)")
            #expect(heavierFeet.isApproximatelyEqual(to: heavier, absoluteTolerance: 1e-9), "at \(zoom)")
            #expect(interval.every / metric.every > 0.75 && interval.every / metric.every < 1.25, "at \(zoom)")
        }
    }

    /// A summit's height on the map is written by `HikeFormat.elevation`,
    /// in feet wherever the roads are signed in miles: Liberia counts in
    /// US units and signs its roads in kilometres.
    @Test("the lines are counted in the unit a summit's height beside them is written in", arguments: [
        "en_US", "en_GB", "en_LR", "en_DE", "en_AU",
    ])
    func unitIsTheSummits(identifier: String) {
        let locale = Locale(identifier: identifier)
        let summit = HikeFormat.elevation(Measurement(value: 1000, unit: .meters), locale: locale)

        #expect((ReliefContours.Unit.reading(in: locale) == .feet) == summit.contains("ft"), "\(summit)")
    }
}
