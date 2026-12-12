//
//  HikeLinkThinningFuzzTests.swift
//  OpenHikesTests
//
//  A link's line thinned to every budget, over five hundred short lines
//  made at random: pauses, lone fixes, fixes on one spot, steps under the
//  document's ten centimetres, and runs back to where the line began or to
//  beside it. Each result is held to what
//  `HikeLinkLine.thinned(_:toAtMost:)` promises rather than to a list of
//  points (PR #2004's review).
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

@Suite("A link's line thinned to every budget")
struct HikeLinkThinningFuzzTests {
    /// A fixed sequence, so a failure names a line that comes back.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    /// A line of 3 to 60 points, each carrying its index as its time in
    /// seconds, so a thinned point says which it was.
    private static func line(using generator: inout Generator) -> [RouteCoordinate] {
        var latitude = 47.0
        var longitude = 12.0
        var line: [RouteCoordinate] = []
        for index in 0..<Int.random(in: 3...60, using: &generator) {
            if index > 0 {
                switch Int.random(in: 0..<6, using: &generator) {
                case 0: break
                case 1: latitude += 1e-7
                case 2: (latitude, longitude) = (line[0].latitude, line[0].longitude)
                case 3: (latitude, longitude) = (line[0].latitude + 2e-5, line[0].longitude)
                default:
                    latitude += Double.random(in: -5e-4...5e-4, using: &generator)
                    longitude += Double.random(in: -5e-4...5e-4, using: &generator)
                }
            }
            let paused = index > 0 && Int.random(in: 0..<4, using: &generator) == 0
            line.append(RouteCoordinate(
                latitude: latitude,
                longitude: longitude,
                elevation: 500,
                timestamp: Date(timeIntervalSince1970: Double(index)),
                boundary: paused ? .paused : nil
            ))
        }
        return line
    }

    /// How many spots `points` are on, as the document writes a point.
    private static func spots(_ points: some Sequence<RouteCoordinate>) -> Int {
        Set(points.map { point in
            let position = HikeLinkPolyline.position(of: point, factor: HikeLinkLine.coordinateFactor)
            return [position.latitude, position.longitude]
        }).count
    }

    /// A line, and what its thinning at any budget is held to.
    private struct Line {
        var points: [RouteCoordinate]
        var pieces: [Range<Int>]
        /// Each piece's anchors, as `HikeLinkLine.anchors(of:in:)` names them.
        var anchors: [[Int]]
        /// Whether each piece is on two spots or more, as the document
        /// writes a point.
        var coversGround: [Bool]

        init(_ points: [RouteCoordinate]) {
            self.points = points
            pieces = points.trailRuns.pieces
            anchors = pieces.map { HikeLinkLine.anchors(of: $0, in: points) }
            coversGround = pieces.map { HikeLinkThinningFuzzTests.spots(points[$0]) > 1 }
        }
    }

    /// What `HikeLinkLine.thinned(_:toAtMost:)` breaks of its promises for
    /// `line` at `budget`.
    private static func failures(thinning line: Line, to budget: Int) -> [String] {
        let thinned = HikeLinkLine.thinned(line.points, toAtMost: budget)
        let limit = max(2, budget)
        let last = line.points.count - 1
        guard last >= limit else { return thinned == line.points ? [] : ["changed a line within its budget"] }
        let kept = thinned.map { Int($0.timestamp?.timeIntervalSince1970 ?? -1) }
        guard kept.count <= limit, kept == kept.sorted(), Set(kept).count == kept.count,
              kept.first == 0, kept.last == last
        else { return ["kept \(kept) of \(last + 1) at budget \(budget)"] }

        var failures: [String] = []
        for (offset, index) in kept.enumerated() where offset > 0 {
            let paused = line.points[(kept[offset - 1] + 1)...index].contains(where: \.isPauseBoundary)
            if thinned[offset].isPauseBoundary != paused { failures.append("misplaced the pause before \(index)") }
        }
        let isKept = Set(kept)
        let room = limit - kept.count
        let everyAnchorFits = line.anchors.reduce(2) { $0 + $1.count } <= limit
        if everyAnchorFits, room > 0 { failures.append("left \(room) of budget \(budget) unspent") }
        for (number, piece) in line.pieces.enumerated() {
            let missing = line.anchors[number].filter { !isKept.contains($0) }
            guard missing.isEmpty else {
                // Left out: whole, and only for want of room.
                if piece.contains(where: { isKept.contains($0) && $0 != 0 && $0 != last }) {
                    failures.append("kept part of \(piece) at budget \(budget)")
                }
                if missing.count <= room || everyAnchorFits {
                    failures.append("left out \(piece), which fitted, at budget \(budget)")
                }
                continue
            }
            // Kept: covering ground exactly where it did.
            let drawnOnGround = Self.spots(piece.filter(isKept.contains).map { line.points[$0] }) > 1
            if piece.count > 1, drawnOnGround != line.coversGround[number] {
                failures.append("drew \(piece) covering ground \(drawnOnGround) at budget \(budget)")
            }
        }
        return failures
    }

    @Test("every budget keeps the line in order with its ends and pauses, and each piece whole or not at all")
    func everyBudget() {
        var generator = Generator(state: 2004)
        var failures: [String] = []
        for _ in 0..<500 {
            let line = Line(Self.line(using: &generator))
            for budget in 0...(line.points.count + 1) {
                failures += Self.failures(thinning: line, to: budget)
            }
            // The fewest points that keep every run, as the document tries
            // them before it goes below.
            let fewest = HikeLinkLine.anchorCount(of: line.points)
            let kept = HikeLinkLine.thinned(line.points, toAtMost: fewest).map(\.timestamp)
            if fewest < line.points.count, kept != line.anchors.joined().sorted().map({ line.points[$0].timestamp }) {
                failures.append("kept \(kept.count) points at the anchors' \(fewest)")
            }
        }
        #expect(failures.isEmpty, "\(failures.count): \(failures.prefix(5))")
    }
}
