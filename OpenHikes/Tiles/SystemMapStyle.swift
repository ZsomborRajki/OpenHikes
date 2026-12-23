//
//  SystemMapStyle.swift
//  OpenHikes
//
//  Which of MapKit's own maps a catalog entry draws, and the configuration for
//  it.
//

import MapKit

/// One of MapKit's own maps, drawn in place of the app's tiles
/// (``TileProvider/systemStyle``).
nonisolated enum SystemMapStyle: String, Hashable, Sendable {
    /// Apple's satellite imagery with its labels, the *Apple Satellite* entry.
    case hybrid = "hybrid"
    /// Apple's vector cartography, the *Apple Maps* entry.
    case standard = "standard"
}

extension SystemMapStyle {
    /// The configuration to draw this map with. Realistic elevation, so terrain
    /// is 3D once the map is tilted. The point-of-interest filter is set here
    /// and not on the view, because a new configuration replaces the map's.
    var configuration: MKMapConfiguration {
        switch self {
        case .standard:
            let standard = MKStandardMapConfiguration(elevationStyle: .realistic)
            standard.pointOfInterestFilter = .includingAll
            return standard
        case .hybrid:
            let hybrid = MKHybridMapConfiguration(elevationStyle: .realistic)
            hybrid.pointOfInterestFilter = .includingAll
            return hybrid
        }
    }

    /// The least tilt, in degrees, that puts terrain under the tiles. Not zero,
    /// so a camera a rounding error off flat does not count as tilted.
    static let terrainPitch: CLLocationDegrees = 1

    /// Whether tiles seen at `pitch` are drawn on terrain. See
    /// `MapCoordinator+TerrainUnderTiles.swift` for why only when tilted.
    static func tilesDrawOnTerrain(atPitch pitch: CLLocationDegrees) -> Bool {
        pitch >= terrainPitch
    }

    /// The configuration under the tile overlay, which hides it: what this
    /// decides is the ground the tiles are drawn on. The satellite map lends
    /// terrain where the standard one does not: realistic draws the Watzmann
    /// exactly as flat as `.flat` does.
    ///
    /// Switching from one of MapKit's maps to tiles has to set one of these, or
    /// the tiles are drawn over whatever was last picked.
    static func underTiles(onTerrain: Bool) -> MKMapConfiguration {
        guard onTerrain else {
            let standard = MKStandardMapConfiguration(elevationStyle: .flat)
            standard.pointOfInterestFilter = .includingAll
            return standard
        }
        return Self.hybrid.configuration
    }
}
