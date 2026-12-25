//
//  DrawnTileHold.swift
//  OpenHikes
//
//  The tiles the map is drawing, held beside the memory tier's `NSCache`, which
//  is free to keep nothing: told that the device is short of memory, it takes
//  in no more, or drops all it is given, until the shortage is over. The draw
//  pass paints from memory alone, so a tile it had asked for was gone again by
//  its redraw, which asked again, without end and with nothing on the screen.
//
//  Not a second cache: a tile stays for the measure it was drawn in and the one
//  after, which is what ``TileMemoryBudget`` takes for a view.
//

import Foundation

nonisolated struct DrawnTileHold: Sendable {
    typealias Tile = TileCache.MemoryTile

    /// The most bytes held, however many tiles the map draws.
    let ceiling: Int

    /// The tiles drawn, or loaded to be drawn, since ``measureStart``.
    private var drawn: [String: Tile] = [:]
    /// Those of the measure before it that have not been drawn since.
    private var drawnBefore: [String: Tile] = [:]
    private var measureStart: ContinuousClock.Instant?
    /// What ``drawn`` and ``drawnBefore`` cost between them.
    private(set) var byteCount = 0
    /// Counts the times every tile was let go of. A load for the map keeps the
    /// one it began in, and is held only in that one: the map it was for may be
    /// gone since, with nothing left to let go of its tile.
    private(set) var round = 0

    init(ceiling: Int) {
        self.ceiling = ceiling
    }

    subscript(key: String) -> Tile? {
        drawn[key] ?? drawnBefore[key]
    }

    /// The tile held under `key`, which stays for another measure. So does one
    /// that is painted in place of a missing tile, which no draw call names.
    mutating func read(_ key: String) -> Tile? {
        if let tile = drawnBefore.removeValue(forKey: key) { drawn[key] = tile }
        return drawn[key]
    }

    /// Holds the tiles one draw call painted, or a load brought for the map.
    ///
    /// - Returns: The tiles whose measures are over, so that the caller frees
    ///   them outside the lock MapKit's drawing threads take.
    mutating func hold(
        _ tiles: [(key: String, tile: Tile)],
        at now: ContinuousClock.Instant
    ) -> [Tile] {
        var released: [Tile] = []
        let isMeasureOver = measureStart.map { $0.duration(to: now) >= TileMemoryBudget.measureLength } ?? true
        if isMeasureOver {
            released = releaseEarlier()
            drawnBefore = drawn
            drawn = [:]
            measureStart = now
        }
        for (key, tile) in tiles { hold(tile, forKey: key) }
        return released
    }

    private mutating func hold(_ tile: Tile, forKey key: String) {
        release(key)
        // The view before this one goes first, then what this measure drew
        // before. Never the newest: its redraw would miss it and load it again.
        if byteCount + tile.byteCost > ceiling { _ = releaseEarlier() }
        if byteCount + tile.byteCost > ceiling { release { _ in true } }
        drawn[key] = tile
        byteCount += tile.byteCost
    }

    private mutating func releaseEarlier() -> [Tile] {
        let released = Array(drawnBefore.values)
        drawnBefore = [:]
        byteCount -= released.reduce(0) { $0 + $1.byteCost }
        return released
    }

    mutating func release(_ key: String) {
        guard let tile = drawn.removeValue(forKey: key) ?? drawnBefore.removeValue(forKey: key) else { return }
        byteCount -= tile.byteCost
    }

    /// Lets go of the tiles whose key `isReleased` answers for.
    mutating func release(where isReleased: (String) -> Bool) {
        for key in Array(drawn.keys) + Array(drawnBefore.keys) where isReleased(key) { release(key) }
    }

    /// Lets go of every tile, those still on their way included.
    mutating func releaseAll() {
        release { _ in true }
        measureStart = nil
        round += 1
    }
}
