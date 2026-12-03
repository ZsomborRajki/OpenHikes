//
//  TileCache+VectorDrawing.swift
//  OpenHikes
//
//  The providers drawn from vector tiles: which loads are, and the
//  downloaded countries' half of a load. A tile a country holds is drawn out
//  of it before the network policy is asked, so it draws with no signal, and
//  before the tile server is, so a country costs the server nothing once it
//  is down. See ``OfflineCountryDrawing``. And a copy the cache drew before
//  the country that holds it was installed, or before the tile server's
//  manifest moved the provider to other archives (``VectorTileArchives``), is
//  not current, wherever it is kept, so the load draws it again from the
//  build there is now. A saved copy waits out a tile server that is failing,
//  rather than be replaced by the raster template's tile. Out of
//  `TileCache.swift`, which is at the length the linter allows.
//

import Foundation
import UIKit

nonisolated extension TileCache {
    /// The client that draws the tiles of `sources` off the tile server, and
    /// the drawing that takes them out of `countries` first: neither for a
    /// cache with no vector source, and no drawing for one given no
    /// countries.
    static func vectorDrawing(
        _ sources: VectorTileArchives?,
        _ session: URLSession,
        _ countries: OfflineCountryArchives?,
        relief: ReliefSquares?
    ) -> (VectorTileClient?, OfflineCountryDrawing?) {
        guard let sources else { return (nil, nil) }
        return (
            VectorTileClient(archives: sources, session: session, relief: relief),
            countries.map { OfflineCountryDrawing(sources: sources, archives: $0, relief: relief) }
        )
    }

    /// Reads the tile server's manifest, unless it was read in the last hour,
    /// so a build of the map that went up while the app was away is drawn
    /// from. Returns at once.
    func refreshVectorArchives() {
        vectorTiles?.archives.refresh()
    }

    /// Whether a load of `key` asks the OpenHikes tile server for a vector
    /// tile before the provider's raster template.
    func isDrawnFromVectorTiles(_ key: String) -> Bool {
        vectorTiles?.draws(key) ?? false
    }

    /// Whether the copy of `key` stored at `storedAt` was drawn before a
    /// downloaded country holding it was installed, or before its provider
    /// moved to other archives, another language or other colors, and so is
    /// not current. The memory tier and the disk ask the same question, so
    /// a copy one turns away the other never hands back. Safe in the draw
    /// pass.
    func isRedrawn(_ key: String, storedAt: Date) -> Bool {
        vectorTiles?.archives.redraws(key, drawnAt: storedAt) == true
            || countryTiles?.redraws(key, drawnAt: storedAt) == true
    }

    /// Whether a saved copy of `key` is on disk that can be drawn, current or
    /// not: what a failing tile server leaves as the tile, rather than the
    /// raster template's (``VectorTileClient/Drawing/unavailable``). The load
    /// that asks has found that copy past its age or drawn before the
    /// archives, the language or the colors it is drawn in now, and draws it
    /// until the server can. A copy that cannot be read is no tile to keep,
    /// so the raster template replaces it as before. Asked off the main
    /// thread, only while the server is failing.
    func hasSavedCopy(ofKey key: String) -> Bool {
        durableImage(forKey: key) != nil
    }

    /// Whether a downloaded country holds the tile `key` names, and so draws
    /// it with no signal whether or not a copy is kept: what auto-save asks
    /// before it keeps one. Reads outlines and the archives' directories,
    /// never a tile. See ``OfflineCountryArchives/holds(_:deepest:)``.
    func isHeldByDownloadedCountry(_ key: String) -> Bool {
        countryTiles?.holds(key) == true
    }

    /// The tile `key` names, drawn out of a downloaded country and filed back
    /// in the tier it was found in, as a tile off the server would be, or
    /// `nil` where no country holds it. `.failed` only when the key was
    /// deleted while it was drawn.
    ///
    /// A map that shades its relief needs the heights of the tile's ground
    /// too. Where the device does not hold them all and `mayFetch`, this is
    /// `nil` as well, and the load goes on to fetch them
    /// (``countryTileWithFetchedHeights(forKey:)``); the map has drawn the
    /// country's tile by then, ahead of them
    /// (``countryTileAheadOfItsHeights(forKey:token:)``). Where it may not,
    /// the tile is drawn with the relief of the squares there are and kept
    /// in no tier, as a tile without its extras is.
    ///
    /// - Parameter mayFetch: Whether the request this load would go on to
    ///   make is allowed: the load's own answer from the network policy,
    ///   asked once for both, so a tile is never left waiting for a request
    ///   the load then declines to make.
    func countryTile(
        forKey key: String,
        wasDurable: Bool,
        token: MutationToken,
        mayFetch: Bool
    ) -> TileLoadResult? {
        switch countryTiles?.answer(forKey: key, mayFetch: mayFetch) {
        case let .png(drawn):
            guard let image = TileImage(data: drawn) else { return nil }
            let fetched = FetchedTile(data: drawn, image: image)
            let tier: StorageTier = wasDurable ? .durable : .browsing
            return storeFetchedTile(fetched, forKey: key, in: tier, token: token) ? .loaded(image) : .failed
        case let .provisional(drawn):
            guard let image = TileImage(data: drawn) else { return nil }
            return publishProvisionalTile(image, forKey: key, token: token) ? .loaded(image) : .failed
        case .awaitsHeights, nil:
            return nil
        }
    }

    /// The tile `key` names as a downloaded country draws it before the
    /// heights its relief is waiting for have been fetched, published to the
    /// memory tier as saved coverage ahead of its refresh is, or `nil` where
    /// that is not what the key is: no country holds it, its map draws no
    /// relief, the device holds every square of its ground, or a fetch is
    /// not allowed, each of which the load itself answers at once.
    ///
    /// What the map draws while a slow elevation request is out: the
    /// country's map is on the disk, and a hiker who downloaded it is not
    /// to look at an empty square for as long as the heights take. The
    /// refresh the map asks for next is the load that fetches them.
    ///
    /// What that costs. Such a tile is drawn twice, the first time here,
    /// ahead of the load gate: no connection, so the rule that this half of
    /// a load opens none stands, but a drawing's worth of work for each tile
    /// of a country downloaded without its heights, and for the tiles on
    /// any country's edge. And until the refresh lands, the first drawing is
    /// what the memory tier holds, so a load that answers once, a card on
    /// *Map Modes* or a share card, is given it as the tile, for as long as
    /// stale coverage answers at the most: the terms a tile drawn without
    /// its extras is already on.
    func countryTileAheadOfItsHeights(forKey key: String, token: MutationToken) -> TileLoadResult? {
        guard networkDecision(for: .interactive).isAllowed,
              let drawn = countryTiles?.aheadOfItsHeights(forKey: key),
              let image = TileImage(data: drawn),
              publishStaleCoverage(image, forKey: key, token: token)
        else { return nil }
        return .stale(image)
    }

    /// The tile `key` names, drawn out of a downloaded country with the
    /// heights its relief needs fetched first, or `nil` where that is not
    /// what the key is: no country holds it, or its map draws no relief.
    /// The half of ``countryTile(forKey:wasDurable:token:mayFetch:)`` that needs the
    /// network, so asked only once the network policy has allowed the load.
    func countryTileWithFetchedHeights(forKey key: String) async -> FetchedTile? {
        switch await countryTiles?.fetched(forKey: key) {
        case let .png(drawn):
            TileImage(data: drawn).map { FetchedTile(data: drawn, image: $0) }
        case let .provisional(drawn):
            TileImage(data: drawn).map { FetchedTile(data: drawn, image: $0, isProvisional: true) }
        case .awaitsHeights, nil:
            nil
        }
    }
}
