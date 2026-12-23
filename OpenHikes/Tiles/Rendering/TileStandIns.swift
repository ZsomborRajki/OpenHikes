//
//  TileStandIns.swift
//  OpenHikes
//
//  Tiles of the map's other colors, drawn where a tile is missing and none may
//  be asked for: the map turns dark with the phone (``MapChoice``) wherever the
//  hiker is, over ground saved or browsed in light.
//
//  A stand-in stays filed under its own map's key and is only ever drawn in
//  passing. Under the missing tile's key it would reach a card on *Map Modes*,
//  or stay on the map once the tile can be had.
//

import MapKit
import Synchronization

nonisolated extension TileOverlay {
    /// Whether missing tiles are stood in for: the map has other colors, and
    /// the network policy refuses the map's own requests.
    var drawsStandIns: Bool {
        otherAppearanceID != nil && !cache.networkDecision(for: .interactive).isAllowed
    }

    /// The stand-in for `path` in memory, or nil. For the draw pass, once it
    /// has asked ``drawsStandIns``.
    func standInImage(at path: MKTileOverlayPath) -> TileImage? {
        standInKey(for: path).flatMap { cache.memoryImage(forKey: $0) }
    }

    /// Brings the stand-in for `path` into memory from the disk, and says
    /// whether there was one. Opens no connection. Nothing is offered to
    /// auto-save, which keeps the map the hiker is on.
    ///
    /// None where a downloaded country holds the tile, which is about to be
    /// drawn from it: the other colors would only flash up first.
    func loadStandIn(at path: MKTileOverlayPath) async -> Bool {
        guard let key = standInKey(for: path), !cache.isHeldByDownloadedCountry(cacheKey(for: path)) else {
            return false
        }
        return await cache.loadStoredTileResult(forKey: key)?.image != nil
    }

    private func standInKey(for path: MKTileOverlayPath) -> String? {
        otherAppearanceID.map { TileCacheKey.namespaced(providerID: $0, z: path.z, x: path.x, y: path.y) }
    }
}

/// The stand-ins one renderer is reading from the disk, and those the disk does
/// not have, which are not looked for on every draw.
nonisolated struct TileStandInSearches: Sendable {
    /// As many as ``CachingTileOverlayRenderer`` keeps of refused tiles.
    private static let maximumAbsent = 1024

    private var underWay: [String: [MKMapRect]] = [:]
    private var absent: Set<String> = []

    /// Puts `rects` behind the search for `key`. `true` where the caller is to
    /// start it.
    mutating func begin(_ key: String, showing rects: [MKMapRect]) -> Bool {
        guard !absent.contains(key) else { return false }
        let isNew = underWay[key] == nil
        var showing = underWay[key] ?? []
        for rect in rects where !showing.contains(where: { MKMapRectEqualToRect($0, rect) }) {
            showing.append(rect)
        }
        underWay[key] = showing
        return isNew
    }

    /// Ends the search for `key`, and returns the rects a find is drawn in.
    mutating func end(_ key: String, found: Bool) -> [MKMapRect] {
        let showing = underWay.removeValue(forKey: key) ?? []
        guard !found else { return showing }
        if absent.count >= Self.maximumAbsent { absent.removeAll() }
        absent.insert(key)
        return []
    }

    /// Test seam: how many the disk was found not to have.
    var absentCount: Int { absent.count }

    mutating func forgetAbsent() {
        absent.removeAll()
    }
}
