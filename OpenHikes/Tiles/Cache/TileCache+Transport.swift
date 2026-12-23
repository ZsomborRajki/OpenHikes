//
//  TileCache+Transport.swift
//  OpenHikes
//
//  How the app introduces itself to a tile server, and what its URLSession will
//  and will not do.
//

import Foundation

nonisolated extension TileCache {

    /// The public repository, the contact point in ``userAgent``. A URL and not
    /// an address: a personal one would ship in every binary and could not be
    /// revoked.
    static let repositoryURL = "https://github.com/ZsomborRajki/OpenHikes"

    /// What every tile request says about who is asking. OSM's tile usage
    /// policy and Overpass's both ask for the application's name *and* a way to
    /// make contact, so both halves are required.
    static let userAgent = "OpenHikes/\(AppVersion.marketing) (iOS; +\(repositoryURL))"

    static func tileSessionConfiguration(
        from configuration: URLSessionConfiguration? = nil
    ) -> URLSessionConfiguration {
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        config.waitsForConnectivity = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        // A backstop under ``TileNetworkPolicy``, so that no path can spend a
        // Low Data Mode allowance on a tile. Expensive access stays allowed: a
        // tile being looked at loads over cellular.
        config.allowsConstrainedNetworkAccess = false
        return config
    }
}
