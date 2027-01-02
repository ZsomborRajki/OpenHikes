//
//  VectorTileArchiveDrawingTests.swift
//  OpenHikesTests
//
//  The one entry both the tile server's tiles and a downloaded country's are
//  drawn through: what it reports of bytes it could not read, which is what
//  the client forgets and a country's drawing logs.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Drawing an archive tile's bytes")
struct VectorTileArchiveDrawingTests {
    private static let tile = VectorTileAddress(z: 14, x: 8800, y: 5700)
    private static let html = Data("<html>Rate limited</html>".utf8)

    private func draw(
        basemap: Data,
        extras: Data?,
        providerID: String = TileProvider.openStreetMap.id,
        region: String = "de_DE",
        heights: ReliefHeights? = nil
    ) -> VectorTileRasterizer.ArchiveDrawing {
        VectorTileRasterizer.png(
            basemap: .init(data: basemap, origin: "basemap"),
            extras: extras.map { .init(data: $0, origin: "extras") },
            from: Self.tile,
            drawing: Self.tile,
            reader: .init(language: "en", locale: Locale(identifier: region)),
            providerID: providerID,
            heights: heights
        )
    }

    @Test("a basemap with readable extras, or none, is drawn whole")
    func readableTileIsDrawn() {
        for extras in [nil, VectorTileFixture.landTile] {
            let drawn = draw(basemap: VectorTileFixture.landTile, extras: extras)
            #expect(drawn.png != nil)
            #expect(!drawn.basemapUnreadable)
            #expect(!drawn.extrasUnreadable)
        }
    }

    @Test("a summit's height is written in the unit of the locale the tile is drawn for, and of no other")
    func summitFollowsTheLocale() {
        let middle = VectorTileFixture.grid / 2
        let summit = VectorTileFixture.Layer(name: "pois", features: [
            .init(
                type: .point,
                properties: ["kind": .string("peak"), "elevation": .double(1888)],
                geometry: VectorTileFixture.points([(middle, middle)])
            ),
        ])
        let basemap = VectorTileFixture.data([VectorTileFixture.land, summit])
        let american = draw(basemap: basemap, extras: nil, region: "en_US").png

        #expect(american != nil)
        #expect(american != draw(basemap: basemap, extras: nil).png)
        #expect(american == draw(basemap: basemap, extras: nil, region: "en_US").png)
    }

    @Test("the contour lines are counted in the unit of the locale the tile is drawn for")
    func contoursFollowTheLocale() {
        let samples = ReliefHeights.side(atZoom: Self.tile.z)
        let hillside = ReliefFixture.heights(tile: Self.tile, side: samples, margin: 8, metersPerSample: 6) { _, row in
            1000 - Float(row) * 3
        }
        let terrain = TileProvider.openHikesTerrain.id
        let drawn = ["en_US", "de_DE"].map { region in
            draw(
                basemap: VectorTileFixture.landTile, extras: nil, providerID: terrain, region: region, heights: hillside
            ).png
        }

        #expect(drawn[0] != nil)
        #expect(drawn[0] != drawn[1])
    }

    @Test("an unreadable basemap draws nothing, and says so")
    func unreadableBasemapDrawsNothing() {
        let drawn = draw(basemap: Self.html, extras: VectorTileFixture.landTile)
        #expect(drawn.png == nil)
        #expect(drawn.basemapUnreadable)
    }

    @Test("unreadable extras leave the basemap drawn, and say so")
    func unreadableExtrasLeaveTheBasemap() {
        let drawn = draw(basemap: VectorTileFixture.landTile, extras: Self.html)
        #expect(drawn.png != nil)
        #expect(!drawn.basemapUnreadable)
        #expect(drawn.extrasUnreadable)
    }
}
