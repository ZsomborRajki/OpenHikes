//
//  MapModesUITests+TerrainDark.swift
//  OpenHikesUITests
//
//  OpenHikes Terrain Dark on *Map Modes*: where its card stands, and that it
//  is chosen like any other map.
//
//  As with the other OpenHikes maps, a launch for UI tests reaches no tile
//  server and no heights, so neither the card nor the map draws a tile.
//  What is held here is the choice and the credit.
//

import XCTest

extension MapModesUITests {
    /// The fourth card, between OpenHikes Terrain, which it is the night's
    /// half of, and Apple's maps. The map behind credits the heights its
    /// relief is shaded from beside OpenStreetMap, as the light one does.
    @MainActor
    func testTheDarkTerrainMapIsTheFourthCardAndCanBeChosen() {
        let app = launchApp()
        openMapModes(in: app)
        let terrain = element("provider-row-osm_terrain", in: app)
        let terrainDark = element("provider-row-osm_terrain_dark", in: app)
        let apple = element("provider-row-apple_maps", in: app)
        XCTAssertTrue(
            terrainDark.waitForExistence(timeout: UITestTimeout.navigation),
            "Map Modes should offer the dark terrain map"
        )
        XCTAssertEqual(terrainDark.label, "OpenHikes Terrain Dark")
        XCTAssertTrue(
            terrain.frame.maxX <= terrainDark.frame.minX && terrainDark.frame.maxX <= apple.frame.minX,
            "the dark terrain map should stand between the terrain map and Apple's — \(terrain.frame), "
                + "\(terrainDark.frame), \(apple.frame)"
        )

        terrainDark.tap()
        XCTAssertTrue(waitUntilSelected(terrainDark), "the tapped map should become the selected one")
        XCTAssertFalse(terrain.isSelected)
        let summary = element("map-style-summary", in: app)
        XCTAssertTrue(
            waitUntil { summary.label.contains("dark colors") && summary.label.contains("shaded hills") },
            "the summary under the row should be the dark terrain map's — \(summary.label)"
        )

        closeMapModes(in: app)
        let credit = element("map-attribution", in: app)
        XCTAssertTrue(
            credit.waitForExistence(timeout: UITestTimeout.navigation),
            "the dark terrain map is drawn from OpenStreetMap's data, and credits it on the map"
        )
        XCTAssertTrue(
            waitUntil { credit.label.contains("Copernicus") },
            "the heights its relief is shaded from should be credited on the map — \(credit.label)"
        )
        openMapModes(in: app)
        XCTAssertTrue(
            element("provider-row-osm_terrain_dark", in: app).isSelected,
            "the choice should hold once the sheet has been closed and opened again"
        )
    }
}
