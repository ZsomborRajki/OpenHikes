//
//  DirectionalPolylineRendererTests+Tiles.swift
//  OpenHikesTests
//
//  Placement at walking scale, where a tile sees little of a long leg or
//  almost none of a recording.
//

import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing

// swiftlint:disable no_magic_numbers

extension DirectionalPolylineRendererTests {
    private func marks(
        of renderer: DirectionalPolylineRenderer,
        near center: MKMapPoint
    ) throws -> [RouteChevron] {
        let tile = MKMapRect(x: center.x - 128, y: center.y - 128, width: 256, height: 256)
        let metrics = try #require(RouteLinePattern.arrowheads.chevronMetrics(forWidth: 6))
        let layout = try #require(RouteChevrons(on: renderer.chevronPath(), in: tile, metrics: metrics, zoomScale: 1))
        return layout.marks
    }

    @Test("a single leg through the tile places only nearby arrows and keeps its spacing around a turn")
    func longLegThroughATile() throws {
        let corner = MKMapPoint(x: 4_000_000, y: 1_000_000)
        // 50,000 spacings and 13 points to the corner. The next arrow is 25
        // points into the turn, even though its leg started far off the tile.
        let points = [
            MKMapPoint(x: corner.x - 38 * 50_000 - 13, y: corner.y),
            corner,
            MKMapPoint(x: corner.x, y: corner.y + 38 * 50_000),
        ]
        let line = MKPolyline(points: points, count: points.count)
        let renderer = Self.renderer(.arrowheads, on: line)
        let nearby = try marks(of: renderer, near: corner)
        #expect(nearby.count < 20)
        #expect(nearby.contains(RouteChevron(x: corner.x - 13, y: corner.y, ux: 1, uy: 0)))
        #expect(nearby.contains(RouteChevron(x: corner.x, y: corner.y + 25, ux: 0, uy: 1)))
    }

    @Test("on an out-and-back a mark at a block boundary belongs to the outward leg exactly once")
    func retracingAcrossBlocks() throws {
        let outward = (0...192).map { MKMapPoint(x: Double($0) * 19, y: 1_000_000) }
        let points = outward + outward.dropLast().reversed()
        let line = MKPolyline(points: points, count: points.count)
        let renderer = Self.renderer(.arrowheads, on: line)
        let center = outward[128]
        let nearby = try marks(of: renderer, near: center)
        let inTile = nearby.filter { abs($0.x - center.x) <= 128 }
        let expected = (-3...3).map { offset in
            RouteChevron(x: center.x + Double(offset) * 38, y: center.y, ux: 1, uy: 0)
        }
        #expect(inTile == expected)
    }

    @Test("a pause outside the tile moves the marks inside it, even after the first draw")
    func aPauseBeforeTheTile() throws {
        let points = (0...400).map { MKMapPoint(x: Double($0) * 10, y: 1_000_000) }
        let line = MKPolyline(points: points, count: points.count)
        let renderer = Self.renderer(.arrowheads, on: line)
        let center = MKMapPoint(x: 38 * 80, y: 1_000_000)
        let before = try marks(of: renderer, near: center)
        #expect(before.contains(RouteChevron(x: center.x, y: center.y, ux: 1, uy: 0)))
        let first = MKPolyline(points: Array(points.prefix(2)), count: 2)
        let rest = MKPolyline(points: Array(points.dropFirst(2)), count: points.count - 2)
        renderer.setRuns([first, rest], pausedLegs: [1])
        let after = try marks(of: renderer, near: center)
        #expect(after.contains(RouteChevron(x: center.x + 10, y: center.y, ux: 1, uy: 0)))
        renderer.setRuns([], pausedLegs: [])
        #expect(try marks(of: renderer, near: center) == before)
    }
}

// swiftlint:enable no_magic_numbers
