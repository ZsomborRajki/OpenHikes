//
//  StubVectorTileManifests.swift
//  OpenHikesTests
//
//  The tile server's manifest as a suite chooses it, counting how often it
//  is read, and manifests to answer with.
//

import Foundation
@testable import OpenHikes
import Testing

nonisolated extension StubTileServer {
    /// A server that gives the map `manifest` and nothing else, or fails where
    /// it is `nil`.
    convenience init(manifest: VectorTileArchiveManifest?) {
        let answer = Self.manifest(manifest.map { TileServerManifest(map: $0, squares: [:]) })
        self.init(["manifest.json": [answer]])
    }

    /// How often the manifest was asked for.
    var manifestReads: Int { paths.count { $0 == "manifest.json" } }

    /// The one reader of a launch that asks this server.
    func manifests(
        bundled: TileServerManifest? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        holding held: HeldRequest? = nil
    ) throws -> TileServerManifestReader {
        TileServerManifestReader(
            server: try #require(URL(string: "https://tiles.example/")),
            bundled: bundled,
            now: now,
            transport: held.map(transport(holding:)) ?? transport
        )
    }
}

/// A manifest as the server writes it, which the app never does.
nonisolated struct ServedManifest: Encodable {
    let manifest: TileServerManifest

    func encode(to encoder: any Encoder) throws {
        try manifest.map.encode(to: encoder)
        var lists = encoder.container(keyedBy: SquareArchive.self)
        for (set, archives) in manifest.squares {
            try lists.encode(archives, forKey: set)
        }
    }
}

nonisolated extension VectorTileArchiveManifest {
    /// One basemap this build draws, and the extras named, at `revision`.
    static func fixture(revision: Int, basemap: String, extras: String? = nil) -> Self {
        Self(
            version: currentVersion,
            revision: revision,
            basemaps: [.init(name: basemap, schema: OfflineCountryManifest.readableSchema, maximumZoom: 15)],
            extras: extras.map { [.init(name: $0, generation: extrasGeneration, minimumZoom: 14)] } ?? []
        )
    }
}
