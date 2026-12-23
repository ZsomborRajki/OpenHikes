//
//  OfflineCountryDarkMapTests.swift
//  OpenHikesTests
//
//  A downloaded country is the vector tiles themselves, so it is every map's
//  that is drawn from them: the OpenHikes map's and OpenHikes Dark's alike,
//  each in its own colors, with no request and no second download. The
//  responses are `StubTileProtocol`'s, which is process-wide, so the suite is
//  serialized.
//

import CoreGraphics
import Foundation
import MapKit
@testable import OpenHikes
import Testing
import UIKit

@Suite("Offline countries: OpenHikes Dark", .serialized)
struct OfflineCountryDarkMapTests {
    /// Zoom 14's tile over Ljubljana, inside the fixture's Slovenia.
    private static let inside = VectorTileAddress(z: 14, x: 8851, y: 5825)
    private let rasterURL = VectorTileServerFixture.rasterURL("tile.png")
    private let source = VectorTileServerFixture.source

    private static func key(_ provider: TileProvider) -> String {
        "\(provider.id)/\(inside.z)/\(inside.x)/\(inside.y)"
    }

    @Test("one downloaded country draws the light map's tile and the dark map's, with no request")
    func oneCountryTwoPictures() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            let stub = TileSandbox(scripted: true, vectorSource: source, countryArchives: archives)
            defer { stub.tearDown() }
            StubTileProtocol.respond { _ in .status(503) }
            archives.replace(with: [try OfflineCountryFixture.slovenia(in: directory, tile: Self.inside)])

            let day = await stub.cache.loadTile(forKey: Self.key(.openStreetMap), url: rasterURL)
            let night = await stub.cache.loadTile(forKey: Self.key(.openHikesDark), url: rasterURL)

            #expect(try VectorTileFixture.image(day, has: "#F2EFE9") && !VectorTileFixture.image(day, has: "#1C1E20"))
            #expect(
                try VectorTileFixture.image(night, has: "#1C1E20") && !VectorTileFixture.image(night, has: "#F2EFE9")
            )
            #expect(StubTileProtocol.requests.isEmpty)
            #expect(stub.cache.isHeldByDownloadedCountry(Self.key(.openHikesDark)))
            #expect(stub.cache.isHeldByDownloadedCountry(Self.key(.openStreetMap)))
        }
    }

    /// The dark tile is about to be drawn out of the country, so the light one
    /// would only flash up ahead of it (`TileStandIns.swift`).
    @Test("no light tile stands in where the country holds the dark one")
    func countryNeedsNoStandIn() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            let stub = TileSandbox(reachable: false, vectorSource: source, countryArchives: archives)
            let overlay = TileOverlay(
                providerID: TileProvider.openHikesDark.id,
                urlTemplate: nil,
                cache: stub.cache,
                autoSaveStore: stub.store
            )
            let path = MKTileOverlayPath(
                x: Self.inside.x, y: Self.inside.y, z: Self.inside.z, contentScaleFactor: 2
            )
            try stub.browse(key: Self.key(.openStreetMap))
            #expect(await overlay.loadStandIn(at: path), "precondition: with no country, it is drawn in light")

            archives.replace(with: [try OfflineCountryFixture.slovenia(in: directory, tile: Self.inside)])

            #expect(await !overlay.loadStandIn(at: path))
        }
    }
}
