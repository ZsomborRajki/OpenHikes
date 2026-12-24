//
//  TilePreviewRenderer.swift
//  OpenHikes
//
//  Draws the map cards on *Map Modes*: four of a provider's own tiles, or a
//  MapKit snapshot of the same ground for Apple's maps.
//

import MapKit
import UIKit

/// Tiles go through ``TileCache`` under the provider's own id, so a card and
/// the map reuse each other's. Nothing here is offered to auto-save: a card is
/// not a map anybody browsed.
@MainActor
enum TilePreviewRenderer {
    /// Apple's cards, which are slow to make and kept nowhere else. Emptied
    /// outright past ``snapshotLimit``.
    private static var snapshots: [String: UIImage] = [:]
    private static let snapshotLimit = 24

    /// The card for `source` over `frame`, or `nil` when it cannot be drawn. A
    /// partly loaded block is `nil` too: a card with a hole in it reads as a
    /// broken map, where the placeholder reads as "not loaded".
    ///
    /// A card of tiles is drawn at every call and never kept here, because the
    /// cache gives some tiles out only for now, such as one still without its
    /// relief.
    ///
    /// - Parameters:
    ///   - style: for the system maps only; tiles are the same in both.
    ///   - side: the card's edge in points, for the snapshotter.
    ///   - cache: injectable for tests, like ``TileOverlay``'s.
    ///   - snapshotter: injectable too, because MapKit's asks Apple's servers.
    static func image(
        for source: TilePreviewSource,
        in frame: TilePreviewFrame,
        style: UIUserInterfaceStyle,
        side: CGFloat,
        cache: TileCache = .shared,
        snapshotter: (SystemMapStyle, TilePreviewFrame, UIUserInterfaceStyle, CGFloat) async -> UIImage? = snapshot
    ) async -> UIImage? {
        guard case let .systemMap(map) = source else {
            return await composite(source, in: frame, cache: cache)
        }
        // The snapshot is taken at the card's size, which Dynamic Type
        // changes; one taken at a smaller size would be stretched.
        let key = "\(map.rawValue)/\(style.rawValue)/\(Int(side.rounded()))/\(frame.z)/\(frame.x)/\(frame.y)"
        if let kept = snapshots[key] { return kept }
        guard let taken = await snapshotter(map, frame, style, side) else { return nil }
        if snapshots.count >= snapshotLimit { snapshots.removeAll() }
        snapshots[key] = taken
        return taken
    }

    /// Four tiles drawn into one square at their own pixel size. Off the main
    /// actor, because every opening of *Map Modes* draws all its cards, and
    /// decoding their tiles can take 50 ms.
    @concurrent
    nonisolated static func composite(
        _ source: TilePreviewSource,
        in frame: TilePreviewFrame,
        cache: TileCache
    ) async -> UIImage? {
        let requests = frame.tiles.compactMap { tile -> (TilePreviewFrame.Tile, String, URL)? in
            guard let key = source.cacheKey(for: tile), let url = source.url(for: tile) else { return nil }
            return (tile, key, url)
        }
        guard requests.count == frame.tiles.count else { return nil }

        let loaded = await withTaskGroup(of: (TilePreviewFrame.Tile, TileImage?).self) { group in
            for (tile, key, url) in requests {
                group.addTask { (tile, await cache.loadTile(forKey: key, url: url)) }
            }
            var images: [(TilePreviewFrame.Tile, TileImage)] = []
            for await (tile, image) in group {
                if let image { images.append((tile, image)) }
            }
            return images
        }
        guard loaded.count == requests.count, let first = loaded.first?.1 else { return nil }

        // Every tile is drawn at the first one's size, so a mixed block still
        // comes out square: OpenStreetMap's drawn tiles are twice the side of
        // the raster tiles that stand in for them.
        let tileSide = first.size.width * first.scale
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let side = tileSide * CGFloat(TilePreviewFrame.tilesPerSide)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            for (tile, image) in loaded {
                image.draw(in: CGRect(
                    x: CGFloat(tile.column) * tileSide,
                    y: CGFloat(tile.row) * tileSide,
                    width: tileSide,
                    height: tileSide
                ))
            }
        }
    }

    /// One of Apple's maps over the same block, in the appearance the card is
    /// shown in, which the map itself follows too.
    private static func snapshot(
        _ map: SystemMapStyle,
        over frame: TilePreviewFrame,
        style: UIUserInterfaceStyle,
        side: CGFloat
    ) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        let world = MKMapSize.world.width
        let rect = frame.unitRect
        options.mapRect = MKMapRect(
            x: rect.originX * world,
            y: rect.originY * world,
            width: rect.side * world,
            height: rect.side * world
        )
        options.size = CGSize(width: side, height: side)
        options.traitCollection = UITraitCollection(userInterfaceStyle: style)
        options.preferredConfiguration = map.configuration
        return try? await MKMapSnapshotter(options: options).start().image
    }
}
