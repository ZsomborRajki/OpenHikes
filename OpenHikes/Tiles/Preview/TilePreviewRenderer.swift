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
final class TilePreviewRenderer {
    typealias Snapshotter = (SystemMapStyle, TilePreviewFrame, UIUserInterfaceStyle, CGFloat) async -> UIImage?

    static let shared = TilePreviewRenderer()

    /// Each card as it was last drawn. Emptied outright past
    /// ``finishedLimit``.
    private var finished: [String: UIImage] = [:]
    private static let finishedLimit = 24

    private let cache: TileCache
    private let snapshotter: Snapshotter

    /// A test passes a cache of its own, and a snapshotter, because MapKit's
    /// asks Apple's servers.
    init(cache: TileCache = .shared, snapshotter: @escaping Snapshotter = TilePreviewRenderer.snapshot) {
        self.cache = cache
        self.snapshotter = snapshotter
    }

    /// The card as it was last drawn, to show while
    /// ``image(for:in:style:side:)`` draws it again.
    func lastImage(
        for source: TilePreviewSource,
        in frame: TilePreviewFrame,
        style: UIUserInterfaceStyle,
        side: CGFloat
    ) -> UIImage? {
        finished[Self.finishedKey(for: source, in: frame, style: style, side: side)]
    }

    /// The card for `source` over `frame`, as it was last drawn where it cannot
    /// be drawn now, and `nil` where it never was. A partly loaded block counts
    /// as not drawn: a card with a hole in it reads as a broken map, where the
    /// placeholder reads as "not loaded".
    ///
    /// A card of tiles is drawn at every call, because the cache gives some
    /// tiles out only for now, such as one still without its relief. A snapshot
    /// is taken once.
    ///
    /// - Parameters:
    ///   - style: for the system maps only; tiles are the same in both.
    ///   - side: the card's edge in points, for the snapshotter.
    func image(
        for source: TilePreviewSource,
        in frame: TilePreviewFrame,
        style: UIUserInterfaceStyle,
        side: CGFloat
    ) async -> UIImage? {
        let key = Self.finishedKey(for: source, in: frame, style: style, side: side)
        let image: UIImage?
        switch source {
        case let .systemMap(map):
            if let taken = finished[key] { return taken }
            image = await snapshotter(map, frame, style, side)
        case .tiles:
            image = await Self.composite(source, in: frame, cache: cache)
        }
        guard let image else { return finished[key] }
        if finished[key] == nil, finished.count >= Self.finishedLimit { finished.removeAll() }
        finished[key] = image
        return image
    }

    private static func finishedKey(
        for source: TilePreviewSource,
        in frame: TilePreviewFrame,
        style: UIUserInterfaceStyle,
        side: CGFloat
    ) -> String {
        let block = "\(frame.z)/\(frame.x)/\(frame.y)"
        return switch source {
        // The snapshot is drawn at the card's size, which Dynamic Type
        // changes; one taken at a smaller size would be stretched.
        case let .systemMap(map): "system/\(map.rawValue)/\(style.rawValue)/\(Int(side.rounded()))/\(block)"
        case let .tiles(providerID, _): "\(providerID)/\(block)"
        }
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
