//
//  OfflineCountryServer.swift
//  OpenHikes
//
//  Where the countries to download are listed and kept: on the OpenHikes tile
//  server, which serves `countries/manifest.json` and each file it names, with
//  ranges so a download resumes where it stopped.
//

import Foundation

protocol OfflineCountryServing: Sendable {
    /// `@concurrent` on the requirement, because off the main actor is the
    /// promise: the manifest is megabytes of outlines, and a plain `nonisolated
    /// async` function would decode it on its caller's, the main actor.
    @concurrent
    func manifest() async throws -> OfflineCountryManifest
    func url(of file: OfflineCountryManifest.File) -> URL
}

nonisolated struct OfflineCountryServer: OfflineCountryServing {
    static let openHikes = Self(root: VectorTileArchives.server)
    static let manifestPath = "countries/manifest.json"
    static let requestTimeout: TimeInterval = 20

    let root: URL

    enum Failure: Error {
        case status(Int)
    }

    @concurrent
    func manifest() async throws -> OfflineCountryManifest {
        var request = URLRequest(
            url: root.appending(path: Self.manifestPath),
            cachePolicy: .reloadRevalidatingCacheData,
            timeoutInterval: Self.requestTimeout
        )
        request.setValue(TileCache.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == Self.httpOK else { throw Failure.status(status) }
        return try OfflineCountryManifest.catalog(from: data)
    }

    /// Under `countries/`, by its name, which is the only place the server's
    /// route serves a country from.
    func url(of file: OfflineCountryManifest.File) -> URL {
        root.appending(path: "countries/\(file.fileName)")
    }

    private static let httpOK = 200
}
