//
//  VectorTileServerFixture.swift
//  OpenHikesTests
//
//  A tile server and the raster server behind it, told apart by host in
//  `StubTileProtocol`'s script. That script is process-wide, so a suite that
//  uses it is serialized.
//

import Foundation
@testable import OpenHikes

nonisolated enum VectorTileServerFixture {
    static let vectorHost = "vector.example.invalid"
    static let rasterHost = "tile.openstreetmap.org"

    // swiftlint:disable force_unwrapping
    /// The tile server's root.
    static let server = URL(string: "https://\(vectorHost)/")!

    /// The basemap on the tile server, with no extras.
    static let source = VectorTileSource(archiveURL: URL(string: "https://\(vectorHost)/planet")!, maximumZ: 15)
    // swiftlint:enable force_unwrapping

    /// The tile server answers every request with `vector`, and the raster
    /// server with a raster tile.
    static func script(vector: StubTileProtocol.Response) {
        StubTileProtocol.respond { url in url.host() == vectorHost ? vector : .tile() }
    }
}
