//
//  ScreenshotMap.swift
//  OpenHikesUITests
//
//  The maps OpenHikes draws itself, and which App Store frame is drawn on
//  which. What the choice has to keep to is *The frames* in
//  `Screenshots/README.md`.
//
//  ``ScreenshotUITests/Frame/map`` is the one place to change it: a frame
//  chooses its map on *Map Modes*, and waits for its tiles by that map's own
//  colors.
//

import Foundation

/// One of the maps drawn from OpenHikes' own vector tiles, by its provider id.
enum ScreenshotMap: String {
    case dark = "osm_dark"
    case openHikes = "osm"
    case paper = "osm_paper"
    case terrain = "osm_terrain"
    case terrainDark = "osm_terrain_dark"

    /// Whether the map is drawn in the dark palette. Its ground is close to the
    /// neutral grey MapKit draws where a tile has not loaded, so the two are
    /// told apart by one exact color: see `ScreenshotUITests+MapPixels.swift`.
    var isDark: Bool {
        self == .dark || self == .terrainDark
    }
}

extension ScreenshotUITests.Frame {
    /// The map the frame is drawn on. Frames 08 to 10 are a sheet, a sheet and
    /// a photograph, and show no map to speak of.
    var map: ScreenshotMap {
        switch self {
        case .terrain: .terrain
        case .trailMaker: .paper
        case .recording: .terrainDark
        case .following: .dark
        case .nearby, .mapModes, .offlineMaps, .photos, .weather, .share: .openHikes
        }
    }
}
