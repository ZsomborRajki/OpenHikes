//
//  VectorTileAreaEdgeCrossingsTests.swift
//  OpenHikesTests
//
//  How a protected area's edge weighs its crossings of the world's grid
//  against one another (`VectorTileLineLabels.edgeCrossings`): the crossings
//  kept are the ones a scan of every pair kept, on park boundaries that
//  wander back and forth across a line of the grid, and the work is counted
//  rather than timed. A crossing asks the two nearest of its grid line on
//  either side, and a crossing of a line across asks the crossings down
//  nearest it, so an edge that crosses one line thousands of times is
//  weighed in one pass, where the scan asked every crossing about every
//  other. The marks a name is tried at are read off these crossings alone,
//  and `VectorTileAreaEdgeTilingTests` holds them to its fixtures.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing

@Suite("Vector tile area edge crossings")
struct VectorTileAreaEdgeCrossingsTests {
    /// Counts the distances a lookup reads.
    private final class Reads {
        var count = 0
    }

    /// The world's grid, in the pictures' pixels at zoom 13, two to a
    /// style pixel, and the line down it the boundaries follow.
    private static let spacing: CGFloat = 1500
    private static let followed: CGFloat = 3000

    @Test("an oscillating park boundary keeps the crossings a scan of every pair kept")
    func oscillatingBoundaryMatchesTheScan() {
        var generator = SeededGenerator()
        var crowdedEdges = 0
        var gaveWayEdges = 0
        for edge in 0..<300 {
            let points = Self.oscillating(using: &generator)
            let origin = CGPoint(
                x: 512 * CGFloat(Int.random(in: 0...8, using: &generator)),
                y: 512 * CGFloat(Int.random(in: 0...8, using: &generator))
            )
            let clearances: [CGFloat] = [200, 400, 625, 1250, 2 * Self.spacing]
            let clearance = clearances.randomElement(using: &generator) ?? 400

            let crossings = VectorTileLineLabels.edgeCrossings(
                of: points,
                origin: origin,
                every: Self.spacing,
                clearance: clearance
            )

            let scan = Self.scan(points, origin: origin, every: Self.spacing, clearance: clearance)
            #expect(crossings == scan.kept, "seed \(generator.seed), edge \(edge)")
            crowdedEdges += scan.crowded > 0 ? 1 : 0
            gaveWayEdges += scan.gaveWay > 0 ? 1 : 0
        }
        #expect(crowdedEdges >= 50, "edges that ran along a grid line, of 300, seed \(generator.seed)")
        #expect(gaveWayEdges >= 50, "edges that crossed a line across near one down, of 300, seed \(generator.seed)")
    }

    /// An edge that runs to and fro across the line down at x = 1,500, 200
    /// pixels each way, crosses it every 200 pixels along. Two crossings
    /// 400 apart are not within a clearance of 400, so the first and the
    /// last crossings have one neighbour within it, and stand.
    @Test("crossings exactly the clearance apart are not near each other")
    func clearanceIsStrict() {
        let toAndFro = (0...6).map { CGPoint(x: $0.isMultiple(of: 2) ? 1400 : 1600, y: 0) }

        let crossings = VectorTileLineLabels.edgeCrossings(of: toAndFro, origin: .zero, every: 1500, clearance: 400)
        let wider = VectorTileLineLabels.edgeCrossings(of: toAndFro, origin: .zero, every: 1500, clearance: 400.5)

        #expect(crossings.map(\.distance) == [100, 1100])
        #expect(wider.isEmpty)
        #expect(crossings == Self.scan(toAndFro, origin: .zero, every: 1500, clearance: 400).kept)
    }

    /// The edge crosses the line down at x = 1,500 after 100 pixels and the
    /// line across at y = 1,500 600 pixels later.
    @Test("a crossing of a line across exactly the clearance from one down stands")
    func acrossAtTheClearanceStands() {
        let corner = [CGPoint(x: 1400, y: 1000), CGPoint(x: 1600, y: 1000), CGPoint(x: 1600, y: 1700)]

        let crossings = VectorTileLineLabels.edgeCrossings(of: corner, origin: .zero, every: 1500, clearance: 600)
        let wider = VectorTileLineLabels.edgeCrossings(of: corner, origin: .zero, every: 1500, clearance: 600.5)

        #expect(crossings.map(\.distance) == [100, 700])
        #expect(wider.map(\.distance) == [100])
    }

    @Test("a grid line's crossing is weighed against the two nearest on either side, never against them all")
    func crowdedReadsTheNearest() {
        let reads = Reads()
        let count = 2000
        let distances = (0..<count).lazy.map { place -> CGFloat in
            reads.count += 1
            return CGFloat(place) * 10
        }

        let crowded = VectorTileLineLabels.crowded(distances, within: 15)

        #expect(crowded == [false] + Array(repeating: true, count: count - 2) + [false])
        #expect(reads.count <= 5 * count, "each crossing and four beside it, where a scan read \(count * count)")
    }

    /// The crossings down stand every 100 pixels from 0 to 199,900.
    @Test("a crossing of a line across asks only the crossings down nearest it, found by halving")
    func neighborFoundByHalving() {
        let reads = Reads()
        let downs = (0..<2000).lazy.map { place -> CGFloat in
            reads.count += 1
            return CGFloat(place) * 100
        }
        let asked: [CGFloat] = [-29, 1029, 1030, 1050, 1071, 199_929, 200_000]

        let near = asked.map { VectorTileLineLabels.hasNeighbor(of: $0, among: downs, within: 30) }

        #expect(near == [true, true, false, false, true, true, false])
        #expect(reads.count <= 13 * asked.count, "eleven halvings and the two either side, of two thousand")
    }

    // MARK: Helpers

    /// A park's boundary that follows field edges along the line down at
    /// x = 3,000: it wanders across it and back as it runs down the map, now
    /// and then back up, crossing the lines across as it goes, sometimes
    /// strays over the next line down, or turns to follow the line across at
    /// y = 3,000 instead, and may close on itself as a ring does. Its points
    /// lie on the archive's eighth-of-a-pixel grid, the line itself among
    /// them.
    private static func oscillating(using generator: inout SeededGenerator) -> [CGPoint] {
        let count = Int.random(in: 2...140, using: &generator)
        let amplitude = CGFloat.random(in: 2...500, using: &generator)
        let step = CGFloat.random(in: 10...400, using: &generator)
        let isAcross = Bool.random(using: &generator)
        var along = CGFloat.random(in: 0...4500, using: &generator)
        var points = (0..<count).map { index in
            along += step * CGFloat.random(in: -0.3...1.5, using: &generator)
            let side: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            let off = switch Int.random(in: 0..<10, using: &generator) {
            case 0: CGFloat(0)
            case 1: side * (spacing + amplitude)
            default: side * amplitude * CGFloat.random(in: 0...1.2, using: &generator)
            }
            let point = CGPoint(x: ((followed + off) * 8).rounded() / 8, y: (along * 8).rounded() / 8)
            return isAcross ? CGPoint(x: point.y, y: point.x) : point
        }
        if let first = points.first, Bool.random(using: &generator) {
            points.append(first)
        }
        return points
    }

    /// What a scan of every pair keeps, and how many crossings each rule
    /// took away.
    private struct Scan {
        let kept: [VectorTileShields.GridCrossing]
        /// Crossings with two more of their grid line near them.
        let crowded: Int
        /// Crossings of a line across, inside the line, near one down.
        let gaveWay: Int
    }

    /// The crossings as they were kept before the lookups were bounded,
    /// every crossing asked about every other: the answers the bounded
    /// lookups are held to.
    private static func scan(
        _ points: [CGPoint],
        origin: CGPoint,
        every spacing: CGFloat,
        clearance: CGFloat
    ) -> Scan {
        let sides = zip(points, points.dropFirst()).filter { $0.0 != $0.1 }
        guard let first = sides.first, let last = sides.last else { return Scan(kept: [], crowded: 0, gaveWay: 0) }
        let before = straightOn(from: first.1, through: first.0, by: clearance)
        let after = straightOn(from: last.0, through: last.1, by: clearance)
        let length = VectorTileLineLabels.length(of: points)
        let all = VectorTileShields.gridCrossings(of: [before] + points + [after], origin: origin, every: spacing)
            .map { VectorTileShields.GridCrossing(distance: $0.distance - clearance, isDown: $0.isDown, line: $0.line) }
        let clean = all.indices.filter { index in
            let near = all.indices.filter { other in
                other != index && all[other].isDown == all[index].isDown && all[other].line == all[index].line
                    && abs(all[other].distance - all[index].distance) < clearance
            }
            return near.count < 2
        }
        .map { all[$0] }
        let downs = clean.filter(\.isDown).map(\.distance)
        let inside = clean.filter { $0.distance >= 0 && $0.distance < length }
        let kept = inside.filter { crossing in
            crossing.isDown || !downs.contains { abs($0 - crossing.distance) < clearance }
        }
        return Scan(kept: kept, crowded: all.count - clean.count, gaveWay: inside.count - kept.count)
    }

    /// The point `distance` on from `end` along the straight line from
    /// `start` through it, as the edge is taken to run on past what a tile
    /// sees.
    private static func straightOn(from start: CGPoint, through end: CGPoint, by distance: CGFloat) -> CGPoint {
        let run = hypot(end.x - start.x, end.y - start.y)
        return CGPoint(
            x: end.x + (end.x - start.x) / run * distance,
            y: end.y + (end.y - start.y) / run * distance
        )
    }
}
