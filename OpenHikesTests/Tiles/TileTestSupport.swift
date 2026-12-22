//
//  TileTestSupport.swift
//  OpenHikesTests
//
//  What several tile suites need and the app does not.
//

import CoreLocation
import Foundation
@testable import OpenHikes

nonisolated extension Fixture {
    /// The catalog's entries that fetch raster tiles, for the checks that say
    /// nothing about a map MapKit draws.
    static let rasterProviders: [TileProvider] = TileProvider.all.filter { !$0.usesSystemBaseMap }
}

nonisolated extension AutoSaveTileStore {
    /// Points the store at a route in one call: the two steps
    /// ``AutoSaveController`` takes, with the corridor built where the caller
    /// is rather than off the main actor between them.
    func setActiveHike(id: UUID, route: [CLLocationCoordinate2D], knownKeys: Set<String>) {
        beginActiveHike(id: id, knownKeys: knownKeys)
        updateCorridor(TileCorridor(route: route, bufferMeters: Self.corridorBufferMeters), for: id)
    }
}
