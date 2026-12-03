//
//  ScreenshotMap.swift
//  OpenHikesUITests
//
//  The four maps OpenHikes draws itself, and which App Store frame is drawn
//  on which.
//
//  The set is as much a showcase of those maps as of the screens over them,
//  so each frame with a map in it names its own, and the four are spread
//  across the set: no two frames that stand side by side in the listing are
//  drawn on the same one, and a light map is followed by a dark one wherever
//  the screens allow. *Map Modes*, frame 05, is where the four are named.
//
//  Changing which frame shows which map is a change to
//  ``ScreenshotUITests/Frame/map`` and to nothing else: a frame chooses its
//  map on *Map Modes* as a hiker does, asks for OpenHikes Pro when the map
//  needs it, and waits for its tiles by that map's own colors.
//

import Foundation

/// One of the maps drawn from OpenHikes' own vector tiles, by the id *Map
/// Modes* offers it under.
enum ScreenshotMap: String {
    case dark = "osm_dark"
    case openHikes = "osm"
    case terrain = "osm_terrain"
    case terrainDark = "osm_terrain_dark"

    /// Whether the map is behind OpenHikes Pro, so a frame drawn on it is
    /// captured with `--ui-test-entitled`, and the listing's description has
    /// to say the map is bought (App Store guideline 2.3.2).
    var needsPro: Bool {
        self == .dark || self == .terrainDark
    }

    /// Whether the map is drawn in the dark palette. Its ground is close to
    /// the neutral grey MapKit draws where a tile has not loaded, so a frame
    /// on it cannot tell the two apart by color: see
    /// `ScreenshotUITests.settleScreenshotMapTiles(in:on:requireTerrain:rejectSmallLoadingPatches:)`.
    var isDark: Bool {
        needsPro
    }
}

extension ScreenshotUITests.Frame {
    /// The map the frame is drawn on.
    ///
    /// - The tilted hero and the drawn trail are on OpenHikes Terrain: relief
    ///   is what a tilt is for, and what a route is planned by.
    /// - The recording is on OpenHikes Terrain Dark and the followed trail on
    ///   OpenHikes Dark, the two frames whose sheet covers half the screen
    ///   in dark appearance, so each is one dark picture from edge to edge.
    /// - Everything else keeps the OpenHikes map a new hiker starts on.
    ///   Frames 08 to 10 are a sheet, a sheet and a photograph, and show no
    ///   map to speak of.
    var map: ScreenshotMap {
        switch self {
        case .terrain, .trailMaker: .terrain
        case .recording: .terrainDark
        case .following: .dark
        case .nearby, .mapModes, .offlineMaps, .photos, .weather, .share: .openHikes
        }
    }
}
