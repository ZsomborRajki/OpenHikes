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

    private func draw(basemap: Data, extras: Data?) -> VectorTileRasterizer.ArchiveDrawing {
        VectorTileRasterizer.png(
            basemap: .init(data: basemap, origin: "basemap"),
            extras: extras.map { .init(data: $0, origin: "extras") },
            from: Self.tile,
            drawing: Self.tile,
            language: "en",
            providerID: TileProvider.openStreetMap.id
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
