//
//  MapCoordinator+TerrainUnderTiles.swift
//  OpenHikes
//
//  The ground the raster tiles are drawn on: the flat map while the map lies
//  flat, the satellite map's terrain once the hiker tilts it.
//
//  MapKit drapes a replacing `MKTileOverlay` over the realistic elevation of
//  the map it replaces, as it drapes every line. Only the satellite map lends
//  terrain: ``SystemMapStyle/underTiles(onTerrain:)`` says why not the
//  standard one.
//
//  Only while tilted, for two reasons:
//
//  - MapKit keeps fetching a replaced map's own tiles, and the satellite map's
//    are imagery. For one view over a mountain: 298 KB under the flat map,
//    833 KB under the satellite map.
//  - On terrain MapKit draws the lines and the pins on the ground, while
//    `convert(_:toPointTo:)` still projects onto a flat map, and
//    ``RouteHitTest`` measures every line tap through it. Seen from 3.5 km
//    straight down, a point on a ridge was 50 points out.
//
//  Switched where the map settles, so a gesture is never cut into by a new
//  configuration. MapKit keeps the camera across one.
//

import MapKit

extension MapView.Coordinator {
    /// Puts the map under the tiles that the camera's tilt asks for. A comparison
    /// on every settle but the one that crosses ``SystemMapStyle/terrainPitch``,
    /// because a configuration redraws the whole map. Nothing over Apple's own
    /// maps, whose configuration is the style's.
    func applyTerrainUnderTiles(on mapView: MKMapView) {
        guard tileOverlay != nil else { return }
        let onTerrain = SystemMapStyle.tilesDrawOnTerrain(atPitch: mapView.camera.pitch)
        guard onTerrain != tilesOnTerrain else { return }
        tilesOnTerrain = onTerrain
        mapView.preferredConfiguration = SystemMapStyle.underTiles(onTerrain: onTerrain)
    }
}
