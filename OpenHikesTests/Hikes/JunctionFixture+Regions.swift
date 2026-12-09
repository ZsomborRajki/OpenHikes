//
//  JunctionFixture+Regions.swift
//  OpenHikesTests
//
//  Regions of the trail graph's z12 grid in a row from west to east, and a
//  sparse line across them: what a GPX file with a point every few
//  kilometres is, for the suites about which regions a line's junctions are
//  read from.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData

// swiftlint:disable no_magic_numbers

extension JunctionFixture {
    /// The region `step` regions east of the one the origin is in, in the
    /// same row.
    static func region(_ step: Int) -> TrailGraphRegion {
        let origin = TrailGraphRegion(containing: at(0, 0), zoom: TrailGraphSquareGrid.regionZoom)
        return TrailGraphRegion(zoom: origin.zoom, x: origin.x + step, y: origin.y)
    }

    /// The point `east` and `north` metres from the middle of ``region(_:)``
    /// `step`. Every region in the row has its middle on one latitude, so a
    /// line from one middle to another runs through the middles between.
    static func inRegion(_ step: Int, _ east: Double = 0, _ north: Double = 0) -> CLLocationCoordinate2D {
        let region = region(step)
        let middle = SlippyTileMath.center(z: region.zoom, x: region.x, y: region.y)
        return CLLocationCoordinate2D(
            latitude: middle.latitude + north / RouteGeometry.metersPerDegreeLatitude,
            longitude: middle.longitude + east
                / (RouteGeometry.metersPerDegreeLatitude * cos(middle.latitude * .pi / 180))
        )
    }

    /// A fork in the middle of ``region(_:)`` `step`, on a trail running east
    /// along the row: the trail goes straight on, and a second arm leaves it
    /// twenty degrees to the left, so a line walked east keeps right.
    ///
    /// Node and way ids are the region's own, so the forks of two regions
    /// merge as two.
    static func fork(inRegion step: Int) -> TrailGraph {
        let base = Int64(100 * (step + 10))
        let arm = 70 * Double.pi / 180
        return TrailGraph(
            nodes: [
                TrailGraphNode(id: base, coordinate: inRegion(step, -300)),
                TrailGraphNode(id: base + 1, coordinate: inRegion(step)),
                TrailGraphNode(id: base + 2, coordinate: inRegion(step, 300)),
                TrailGraphNode(id: base + 3, coordinate: inRegion(step, 300 * sin(arm), 300 * cos(arm))),
            ],
            edges: [
                edge(way: base, index: 0, from: base, to: base + 1),
                edge(way: base, index: 1, from: base + 1, to: base + 2),
                edge(way: base + 1, index: 0, from: base + 1, to: base + 3),
            ]
        )
    }

    /// The trail running east through the middle of ``region(_:)`` `step`,
    /// with no junction on it: what an end region holds when the fork is in
    /// a region between.
    static func trail(inRegion step: Int) -> TrailGraph {
        let base = Int64(100 * (step + 10))
        return TrailGraph(
            nodes: [
                TrailGraphNode(id: base, coordinate: inRegion(step, -300)),
                TrailGraphNode(id: base + 1, coordinate: inRegion(step, 300)),
            ],
            edges: [edge(way: base, index: 0, from: base, to: base + 1)]
        )
    }

    /// A line through `points`, the leg arriving at each index in `paused`
    /// a pause.
    static func line(_ points: [CLLocationCoordinate2D], pausedAt paused: Set<Int> = []) -> [RouteCoordinate] {
        points.enumerated().map { index, point in
            RouteCoordinate(
                latitude: point.latitude,
                longitude: point.longitude,
                boundary: paused.contains(index) ? .paused : nil
            )
        }
    }
}

// swiftlint:enable no_magic_numbers
