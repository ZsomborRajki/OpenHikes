//
//  HikeLinkThinningTests.swift
//  OpenHikesTests
//
//  A link's line thinned to fit its document, read back as openhikes.app
//  draws it: cut at its breaks into pieces, a piece of two points or more
//  drawn as a line and one of a single point as nothing
//  (`HikeLinkGolden.pieces`). Every walked run the document keeps has to come
//  back as one of those lines, from where the hike's run starts to where it
//  ends, so none runs across a pause (#1989).
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("A link's line thinned to fit")
struct HikeLinkThinningTests {
    private typealias Spot = (latitude: Double, longitude: Double)

    /// What openhikes.app draws for a document.
    private struct Drawn {
        /// Every point of the line, in order.
        var points: [Spot]
        /// The pieces of two points or more, each drawn as a line.
        var lines: [[Spot]]
        var breaks: [Int]
    }

    private static let start = Date(timeIntervalSince1970: 1_780_000_000)
    private static let pauseStep = 1e-4

    /// Walked runs of `counts[i]` points each, one after another northwards
    /// from 40° N: `step(i)` degrees between a run's points, and a pause of
    /// ``pauseStep`` degrees and a minute before every run but the first. A
    /// second a point, on a line that bends and climbs as it goes, so its
    /// streams weigh what a recording's do.
    private static func walk(_ counts: [Int], step: (Int) -> Double = { _ in 9e-5 }) -> [[RouteCoordinate]] {
        var latitude = 40.0
        var second = 0.0
        return counts.indices.map { run in
            (0..<counts[run]).map { index in
                if run > 0 || index > 0 {
                    latitude += index == 0 ? pauseStep : step(run)
                    second += index == 0 ? 60 : 1
                }
                return RouteCoordinate(
                    latitude: latitude,
                    longitude: 12 + sin(latitude * 500) * 0.01,
                    elevation: 600 + sin(second / 300) * 400,
                    timestamp: start.addingTimeInterval(second),
                    boundary: index == 0 && run > 0 ? .paused : nil
                )
            }
        }
    }

    private static func source(_ route: [RouteCoordinate]) -> HikeLinkDocument.Source {
        HikeLinkDocument.Source(
            title: "Many Stops",
            date: start,
            recorded: true,
            tintHex: HikeLinkDocument.defaultTint,
            route: route,
            distanceMeters: route.lengthMeters,
            places: [],
            timeZone: .gmt
        )
    }

    private static func drawn(_ data: Data) throws -> Drawn {
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let line = try #require(json["line"] as? [String: Any])
        let points = HikeLinkGolden.coordinates(try #require(line["points"] as? String))
        let breaks = try #require(line["breaks"] as? [Int])
        let lines = HikeLinkGolden.pieces(count: points.count, breaks: breaks)
            .filter { $0.count > 1 }
            .map { Array(points[$0]) }
        return Drawn(points: points, lines: lines, breaks: breaks)
    }

    private static func isSameSpot(_ spot: Spot?, _ point: RouteCoordinate?) -> Bool {
        guard let spot, let point else { return false }
        return spot.latitude.isApproximatelyEqual(to: point.latitude, absoluteTolerance: 1e-6)
            && spot.longitude.isApproximatelyEqual(to: point.longitude, absoluteTolerance: 1e-6)
    }

    /// A point's latitude as the document writes it: every point of
    /// ``walk(_:step:)`` lies further north than the one before.
    private static func key(_ latitude: Double) -> Int {
        Int((latitude * HikeLinkLine.coordinateFactor).rounded())
    }

    @Test("a line thinned to fit keeps every walked run, the short ones too, from its first point to its last")
    func everyRunKept() throws {
        // A hundred long runs, each followed by one of two points: a stride
        // over the whole line kept one point of a short run, which the web
        // draws as nothing.
        let runs = Self.walk((0..<200).map { $0.isMultiple(of: 2) ? 1200 : 2 })
        let route = runs.flatMap(\.self)
        let made = try HikeLinkDocument.make(from: Self.source(route))
        #expect(made.data.count <= HikeLinkDocument.maximumBytes)

        let drawn = try Self.drawn(made.data)
        #expect(drawn.points.count < route.count)
        #expect(drawn.breaks.count == runs.count - 1)
        #expect(drawn.lines.count == runs.count)
        let misdrawn = zip(drawn.lines, runs).filter { line, run in
            !Self.isSameSpot(line.first, run.first) || !Self.isSameSpot(line.last, run.last)
        }
        #expect(misdrawn.isEmpty)
    }

    @Test("a short run out to a spot and back is drawn out and back, never from its start to the same spot")
    func closedRunsCoverGround() throws {
        // A hundred long runs, each followed by one of three points that ends
        // where it began: a stride that skipped its middle point drew it
        // from a spot to itself, which is nothing.
        var runs = Self.walk((0..<200).map { $0.isMultiple(of: 2) ? 1200 : 3 })
        for run in runs.indices where !run.isMultiple(of: 2) {
            runs[run][2].latitude = runs[run][0].latitude
            runs[run][2].longitude = runs[run][0].longitude
        }
        let route = runs.flatMap(\.self)
        let made = try HikeLinkDocument.make(from: Self.source(route))
        #expect(made.data.count <= HikeLinkDocument.maximumBytes)

        let drawn = try Self.drawn(made.data)
        #expect(drawn.points.count < route.count)
        #expect(drawn.lines.count == runs.count)
        let collapsed = zip(drawn.lines, runs).filter { line, run in
            run.count == 3 && !line.contains { Self.isSameSpot($0, run[1]) }
        }
        #expect(collapsed.isEmpty)
    }

    @Test("a line with more runs than a document holds lets the shortest go, whole, and joins none across a pause")
    func shortestRunsGiveWay() throws {
        // Forty thousand runs of a leg each, in fifty lengths: their ends and
        // breaks come to more than the document holds.
        let runs = Self.walk(Array(repeating: 2, count: 40_000)) { run in 1e-5 * Double(1 + (run * 37) % 50) }
        let route = runs.flatMap(\.self)
        let made = try HikeLinkDocument.make(from: Self.source(route))
        #expect(made.data.count <= HikeLinkDocument.maximumBytes)

        let drawn = try Self.drawn(made.data)
        #expect(!drawn.lines.isEmpty)
        #expect(drawn.lines.count < runs.count)
        // The start and the finish are the hike's, whatever gave way.
        #expect(Self.isSameSpot(drawn.points.first, route.first))
        #expect(Self.isSameSpot(drawn.points.last, route.last))

        // Each line drawn is one run, from its first point to its last.
        let runStarting = Dictionary(uniqueKeysWithValues: runs.indices.map { (Self.key(runs[$0][0].latitude), $0) })
        let kept = drawn.lines.compactMap { line in runStarting[Self.key(line[0].latitude)] }
        #expect(kept.count == drawn.lines.count)
        let misdrawn = zip(drawn.lines, kept).filter { line, run in
            line.count != 2 || !Self.isSameSpot(line.last, runs[run].last)
        }
        #expect(misdrawn.isEmpty)

        // And the runs kept are the longest.
        let lengths = runs.map { $0[1].legMeters(from: $0[0]) }
        let keptRuns = Set(kept)
        let shortestKept = keptRuns.map { lengths[$0] }.min() ?? 0
        let longestGone = runs.indices.filter { !keptRuns.contains($0) }.map { lengths[$0] }.max() ?? 0
        #expect(shortestKept >= longestGone)
    }
}
