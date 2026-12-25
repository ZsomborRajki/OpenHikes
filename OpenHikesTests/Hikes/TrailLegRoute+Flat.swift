//
//  TrailLegRoute+Flat.swift
//  OpenHikesTests
//
//  A route written and read by its fields, as most suites do.
//

import Foundation
@testable import OpenHikes
import OpenHikesData

nonisolated extension TrailLegRoute {
    var distanceMeters: Double { path.distanceMeters }
    var travelTime: TimeInterval? { path.travelTime }

    init(
        coordinates: [RouteCoordinate],
        distanceMeters: Double,
        snap: TrailLegSnap,
        travelTime: TimeInterval? = nil,
        alternatives: [TrailLegPath] = []
    ) {
        self.init(
            path: TrailLegPath(coordinates: coordinates, distanceMeters: distanceMeters, travelTime: travelTime),
            snap: snap,
            alternatives: alternatives
        )
    }
}

nonisolated extension TrailLeg {
    var travelTime: TimeInterval? { path.travelTime }
}
