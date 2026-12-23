//
//  TileCorridor.swift
//  OpenHikes
//
//  A route's bounding box padded by a fixed buffer, which keeps auto-saved
//  tiles near the trail.
//

import CoreLocation

/// `nonisolated`: used by ``AutoSaveTileStore``, off the main actor. The
/// antimeridian and the padding are ``TileBoundingBox``'s, which the downloader
/// enumerates through too, so the two agree on what is near the route.
nonisolated struct TileCorridor: Sendable {
    /// `nil` for an empty route.
    private let box: TileBoundingBox?

    init(route: [CLLocationCoordinate2D], bufferMeters: CLLocationDistance) {
        box = TileBoundingBox(route: route)?.padded(byMeters: bufferMeters)
    }

    /// Whether tile `z/x/y` overlaps the padded box at all, edge tiles
    /// included.
    func overlaps(z: Int, x: Int, y: Int) -> Bool {
        box?.contains(z: z, x: x, y: y) ?? false
    }
}
