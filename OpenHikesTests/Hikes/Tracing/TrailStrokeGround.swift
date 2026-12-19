//
//  TrailStrokeGround.swift
//  OpenHikesTests
//
//  The ground the suites about drawing a route with a finger draw on: a
//  ridge path with a side path leaving it half way, and a road beside it.
//
//  Laid along lines of latitude and longitude, so a test can say where a
//  matched line is by one number: a point on the ridge has the ridge's
//  longitude, and one on the side path the junction's latitude.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData

// A made-up hillside: its coordinates are numbers with no better name than
// themselves.
// swiftlint:disable no_magic_numbers

enum TrailStrokeGround {
    /// The ridge path's line of longitude.
    static let ridgeLongitude = 12.8317
    /// The ridge path's nodes, south to north: about 111 m apart.
    static let ridgeLatitudes = stride(from: 47.7180, through: 47.72601, by: 0.0010).map(\.self)
    /// Where the side path leaves the ridge.
    static let junctionLatitude = 47.7220
    /// The side path's nodes after the junction, west to east: about 112 m
    /// apart.
    static let sideLongitudes = (1...4).map { ridgeLongitude + Double($0) * 0.0015 }
    /// One degree of longitude here, in metres.
    static let metersPerDegreeLongitude = RouteGeometry.metersPerDegreeLongitude(atLatitude: junctionLatitude)

    static func onRidge(_ latitude: Double, eastMeters: Double = 0) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: latitude,
            longitude: ridgeLongitude + eastMeters / metersPerDegreeLongitude
        )
    }

    static func onSide(_ longitude: Double, northMeters: Double = 0) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: junctionLatitude + northMeters / RouteGeometry.metersPerDegreeLatitude,
            longitude: longitude
        )
    }

    /// The ridge and the side path, and with `road` a street running beside
    /// the ridge, `roadMeters` east of it and joined to it at both ends.
    static func graph(roadMetersEast roadMeters: Double? = nil) -> TrailGraph {
        var nodes: [TrailGraphNode] = []
        var edges: [TrailGraphEdge] = []
        func way(_ id: Int64, name: String, highway: String?, through ids: [Int64]) {
            let places = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.coordinate) })
            for (index, pair) in zip(ids, ids.dropFirst()).enumerated() {
                guard let from = places[pair.0], let to = places[pair.1] else { continue }
                edges.append(
                    TrailGraphEdge(
                        id: TrailGraphEdgeID(wayID: id, segmentIndex: index),
                        fromNodeID: pair.0,
                        toNodeID: pair.1,
                        lengthMeters: RouteGeometry.distanceMeters(from: from, to: to),
                        name: name,
                        highway: highway
                    )
                )
            }
        }
        let ridge = ridgeLatitudes.enumerated().map { index, latitude in
            TrailGraphNode(id: Int64(index + 1), coordinate: onRidge(latitude))
        }
        nodes += ridge
        let side = sideLongitudes.enumerated().map { index, longitude in
            TrailGraphNode(id: Int64(index + 21), coordinate: onSide(longitude))
        }
        nodes += side
        way(10, name: "Ridge Path", highway: "path", through: ridge.map(\.id))
        let junction = ridge.first { $0.coordinate.latitude == junctionLatitude }?.id ?? 5
        way(20, name: "Side Path", highway: "path", through: [junction] + side.map(\.id))
        if let roadMeters {
            let road = ridgeLatitudes.dropFirst().dropLast().enumerated().map { index, latitude in
                TrailGraphNode(id: Int64(index + 41), coordinate: onRidge(latitude, eastMeters: roadMeters))
            }
            nodes += road
            way(30, name: "Valley Road", highway: "tertiary", through: [1] + road.map(\.id) + [Int64(ridge.count)])
        }
        return TrailGraph(nodes: nodes, edges: edges)
    }

    static func index(roadMetersEast roadMeters: Double? = nil) -> TrailMatcherGraphIndex {
        TrailMatcherGraphIndex(graph: graph(roadMetersEast: roadMeters), network: .walking)
    }

    /// A stroke through `spots`, with a point every few metres between them
    /// as a finger leaves them.
    static func stroke(through spots: [CLLocationCoordinate2D], reach: Double = 40) -> TrailStroke {
        TrailStroke(TrailStrokeGeometry.resampled(spots, every: 8, limit: 4000), reachMeters: reach)
    }
}

// swiftlint:enable no_magic_numbers
