//
//  HikeLinkThinningTests.swift
//  OpenHikesTests
//
//  A link's line thinned to fit its document, read back as openhikes.app
//  draws it: cut at its breaks into pieces, a piece of two points or more
//  drawn as a line and one of a single point as nothing
//  (`HikeLinkGolden.pieces`).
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
    private static let step = 9e-5
    private static let pauseStep = 1e-4

    /// Walked runs of `counts[i]` points each, one after another northwards
    /// from 40° N: ``step`` degrees between a run's points, and a pause of
    /// ``pauseStep`` degrees and a minute before every run but the first. A
    /// second a point, on a line that bends and climbs as it goes, so its
    /// streams weigh what a recording's do.
    private static func walk(_ counts: [Int]) -> [[RouteCoordinate]] {
        var latitude = 40.0
        var second = 0.0
        return counts.indices.map { run in
            (0..<counts[run]).map { index in
                if run > 0 || index > 0 {
                    latitude += index == 0 ? pauseStep : step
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
    /// ``walk(_:)`` lies further north than the one before.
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

    @Test("a line with more pauses than a document holds still fits, from start to finish, no run joined to the next")
    func morePausesThanFit() throws {
        // One run in a hundred is long enough for a stride to draw.
        let runs = Self.walk((0..<40_000).map { $0.isMultiple(of: 100) ? 300 : 2 })
        let route = runs.flatMap(\.self)
        let made = try HikeLinkDocument.make(from: Self.source(route))
        #expect(made.data.count <= HikeLinkDocument.maximumBytes)

        let drawn = try Self.drawn(made.data)
        #expect(Self.isSameSpot(drawn.points.first, route.first))
        #expect(Self.isSameSpot(drawn.points.last, route.last))

        var runAt: [Int: Int] = [:]
        for (run, points) in runs.enumerated() {
            for point in points { runAt[Self.key(point.latitude)] = run }
        }
        let runOf = drawn.points.map { runAt[Self.key($0.latitude)] }
        #expect(!runOf.contains(nil))
        // A break wherever the next point is another run's, and nowhere else.
        #expect(drawn.breaks == runOf.indices.dropFirst().filter { runOf[$0] != runOf[$0 - 1] })
        #expect(!drawn.lines.isEmpty)
    }
}
