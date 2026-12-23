//
//  TileCache+VectorDrawing.swift
//  OpenHikes
//
//  The providers drawn from vector tiles: which loads are, and the downloaded
//  countries' half of a load. A tile a country holds is drawn before the
//  network policy or the tile server is asked, so it needs no signal. See
//  ``OfflineCountryDrawing``.
//

import Foundation
import UIKit

nonisolated extension TileCache {
    /// The client that draws the tiles of `sources` off the tile server, and
    /// the drawing that takes them out of `countries` first. Neither without a
    /// vector source.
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
    /// so a new build of the map is drawn from. Returns at once.
    func refreshVectorArchives() {
        vectorTiles?.archives.refresh()
    }

    /// Whether a load of `key` asks the OpenHikes tile server before the
    /// provider's raster template.
    func isDrawnFromVectorTiles(_ key: String) -> Bool {
        vectorTiles?.draws(key) ?? false
    }

    /// Whether the copy of `key` stored at `storedAt` was drawn before a
    /// downloaded country holding it was installed, or before its provider
    /// moved to other archives, another language or other colors, and so is not
    /// current. Memory and disk ask this same question, or one would hand back
    /// what the other turned away. Safe in the draw pass.
    func isRedrawn(_ key: String, storedAt: Date) -> Bool {
        vectorTiles?.archives.redraws(key, drawnAt: storedAt) == true
            || countryTiles?.redraws(key, drawnAt: storedAt) == true
    }

    /// Whether a saved copy of `key` can be drawn, current or not, which a
    /// failing tile server leaves as the tile
    /// (``VectorTileClient/Drawing/unavailable``). Reads the file, so asked off
    /// the main thread and only then.
    func hasSavedCopy(ofKey key: String) -> Bool {
        durableImage(forKey: key) != nil
    }

    /// Whether a downloaded country holds the tile `key` names, which auto-save
    /// asks before it keeps one. Reads outlines and the archives' directories,
    /// never a tile. See ``OfflineCountryArchives/holds(_:deepest:)``.
    func isHeldByDownloadedCountry(_ key: String) -> Bool {
        countryTiles?.holds(key) == true
    }

    /// The tile `key` names, drawn out of a downloaded country and filed in the
    /// tier it was found in, or `nil` where no country holds it. `.failed` only
    /// when the key was deleted while it was drawn. One drawn without the extras
    /// the country should have for it is kept on no disk.
    ///
    /// A map with relief needs the tile's heights too. Where the device lacks
    /// some and `mayFetch`, this is `nil` as well and the load goes on to fetch
    /// them (``countryTileWithFetchedHeights(forKey:)``). Where it may not, the
    /// tile is drawn with the relief there is and kept on no disk.
    ///
    /// - Parameter mayFetch: The load's own answer from the network policy,
    ///   asked once for both, so a tile never waits for a request the load then
    ///   declines to make.
    func countryTile(
        forKey key: String,
        wasDurable: Bool,
        token: MutationToken,
        mayFetch: Bool
    ) -> TileLoadResult? {
        let readAt = Date()
        switch countryTiles?.answer(forKey: key, mayFetch: mayFetch) {
        case let .png(drawn):
            guard let image = TileImage(data: drawn) else { return nil }
            let fetched = FetchedTile(data: drawn, image: image)
            let tier: StorageTier = wasDurable ? .durable : .browsing
            return storeFetchedTile(fetched, forKey: key, in: tier, token: token) ? .loaded(image) : .failed
        case let .provisional(drawn):
            guard let image = TileImage(data: drawn) else { return nil }
            return publishStaleCoverage(image, forKey: key, token: token, readAt: readAt) ? .loaded(image) : .failed
        case .awaitsHeights, nil:
            return nil
        }
    }

    /// The tile `key` names as a downloaded country draws it before the heights
    /// its relief waits for are fetched, published as stale coverage is. `nil`
    /// where the key has nothing to wait for or a fetch is not allowed, which
    /// the load itself answers at once.
    ///
    /// The country's map is on the disk, so the hiker does not look at an empty
    /// square while a slow elevation request is out. The price is a tile drawn
    /// twice, the first time ahead of the load gate, and until the refresh
    /// lands a load that answers once, such as a share card's, gets the tile
    /// without its whole relief.
    func countryTileAheadOfItsHeights(forKey key: String, token: MutationToken) -> TileLoadResult? {
        guard networkDecision(for: .interactive).isAllowed,
              let drawn = countryTiles?.aheadOfItsHeights(forKey: key),
              let image = TileImage(data: drawn),
              publishStaleCoverage(image, forKey: key, token: token)
        else { return nil }
        return .stale(image)
    }

    /// The tile `key` names, drawn out of a downloaded country once the heights
    /// its relief needs are fetched, or `nil` where no country holds it or its
    /// map draws no relief. Uses the network, so asked only once the policy has
    /// allowed the load.
    func countryTileWithFetchedHeights(forKey key: String) async -> FetchedTile? {
        let readAt = Date()
        return switch await countryTiles?.fetched(forKey: key) {
        case let .png(drawn):
            TileImage(data: drawn).map { FetchedTile(data: drawn, image: $0) }
        case let .provisional(drawn):
            TileImage(data: drawn).map { FetchedTile(data: drawn, image: $0, isProvisional: true, readAt: readAt) }
        case .awaitsHeights, nil:
            nil
        }
    }
}
