//
//  VectorTileArchiveManifest.swift
//  OpenHikes
//
//  Which archives on the OpenHikes tile server the map is drawn from: the
//  server keeps this at its root, `manifest.json`, and the app bundles the one
//  of its day, which `Scripts/vector-archives.sh publish` puts there. How the
//  lists move the installed apps is *Tiles* in the repository instructions.
//

import Foundation

nonisolated struct VectorTileArchiveManifest: Codable, Equatable, Sendable {
    static let currentVersion = 1
    /// The newest layout of the extras this build draws, and every earlier one,
    /// which only lacks what later ones added. The countries' list has the
    /// figure, because the cutting tool compiles that file and not this one.
    static let extrasGeneration = OfflineCountryManifest.readableExtrasGeneration

    var version: Int
    /// Raised by every publish, so that of two manifests the newer is known.
    var revision: Int
    /// Newest first: a build draws the first it can.
    var basemaps: [Basemap]
    /// Newest first too.
    var extras: [Extras]

    struct Basemap: Codable, Equatable, Sendable {
        /// The archive's object key on the server, without `.pmtiles`.
        var name: String
        /// The generation of the Protomaps basemap's layers it holds.
        var schema: Int
        /// The deepest zoom it holds.
        var maximumZoom: Int

        var isDrawn: Bool {
            schema == OfflineCountryManifest.readableSchema
                && VectorTileArchiveManifest.isArchiveName(name)
                && VectorTileArchiveManifest.zooms.contains(maximumZoom)
        }
    }

    struct Extras: Codable, Equatable, Sendable {
        var name: String
        var generation: Int
        /// The widest zoom the map asks it for.
        var minimumZoom: Int

        var isDrawn: Bool {
            (1...VectorTileArchiveManifest.extrasGeneration).contains(generation)
                && VectorTileArchiveManifest.isArchiveName(name)
                && VectorTileArchiveManifest.zooms.contains(minimumZoom)
        }
    }

    /// What this build draws from `server`: the first basemap it can, with the
    /// first extras it can, if any. `nil` where there is no such basemap.
    func source(on server: URL) -> VectorTileSource? {
        guard version == Self.currentVersion, let basemap = basemaps.first(where: \.isDrawn) else { return nil }
        let drawnExtras = extras.first(where: \.isDrawn)
        return VectorTileSource(
            archiveURL: server.appending(path: basemap.name),
            maximumZ: basemap.maximumZoom,
            extras: drawnExtras.map { .init(archiveURL: server.appending(path: $0.name), minimumZ: $0.minimumZoom) }
        )
    }

    /// The zooms a slippy-map archive can hold.
    private static let zooms = 0...30

    /// Whether `name` is one the tile server's route serves an archive under:
    /// lower-case letters, digits and single hyphens. A name off the network
    /// can then name nothing but an archive there.
    static func isArchiveName(_ name: String) -> Bool {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        return (1...64).contains(name.count)
            && parts.allSatisfy { part in
                !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
            }
    }

    /// The bundled manifest, which ``SquareArchiveServer/Listing/bundled``
    /// reads too.
    static var bundledURL: URL? {
        Bundle.main.url(forResource: "VectorTileArchiveManifest", withExtension: "json")
    }

    /// The manifest this build was made with, or `nil` if it cannot be read,
    /// which `VectorTileArchiveManifestTests` holds against.
    static let bundled: Self? = {
        guard let url = bundledURL,
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()
}
