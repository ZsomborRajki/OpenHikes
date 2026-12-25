//
//  DrawnTileHoldTests.swift
//  OpenHikesTests
//
//  How long the tiles the map draws are held, and how much of them. What the
//  map draws with them is `TileRendererShortMemoryTests`.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Drawn tile hold")
struct DrawnTileHoldTests {
    private static let measure = TileMemoryBudget.measureLength
    private let start = ContinuousClock.now
    private let tile: TileCache.MemoryTile

    init() throws {
        tile = TileCache.MemoryTile(image: try #require(Fixture.tileImage()), storedAt: Date())
    }

    private func hold(ofTiles count: Int = 100) -> DrawnTileHold {
        DrawnTileHold(ceiling: count * tile.byteCost)
    }

    private func tiles(_ keys: String...) -> [(key: String, tile: DrawnTileHold.Tile)] {
        keys.map { ($0, tile) }
    }

    @Test("a tile stays for the measure it was drawn in and the one after")
    func staysForTwoMeasures() {
        var hold = hold()
        _ = hold.noteDrawn(tiles("a"), at: start)
        _ = hold.noteDrawn(tiles("b"), at: start + Self.measure)
        #expect(hold["a"] != nil)

        let released = hold.noteDrawn(tiles("c"), at: start + Self.measure * 2)

        #expect(released.count == 1)
        #expect(hold["a"] == nil)
        #expect(hold["b"] != nil && hold["c"] != nil)
        #expect(hold.byteCount == 2 * tile.byteCost)
    }

    @Test("a tile drawn again stays, however long the map stands still between")
    func drawnAgainStays() {
        var hold = hold()
        for minute in 0..<5 {
            _ = hold.noteDrawn(tiles("a"), at: start + .seconds(60 * minute))
            #expect(hold["a"] != nil)
        }
        #expect(hold.byteCount == tile.byteCost, "and is counted once")
    }

    @Test("no more is held than the ceiling, and the view before goes first")
    func staysUnderTheCeiling() {
        var hold = hold(ofTiles: 2)
        _ = hold.noteDrawn(tiles("a"), at: start)
        _ = hold.noteDrawn(tiles(), at: start + Self.measure)

        _ = hold.noteDrawn(tiles("b", "c", "d"), at: start + Self.measure)

        #expect(hold["a"] == nil)
        #expect(hold["b"] != nil && hold["c"] != nil)
        #expect(hold["d"] == nil)
        #expect(hold.byteCount == 2 * tile.byteCost)
    }

    @Test("once let go, a tile that lands is held only when the map draws again")
    func releasedHoldsNothingUntilTheNextDraw() {
        var hold = hold()
        _ = hold.noteDrawn(tiles("a"), at: start)

        hold.releaseAll()
        _ = hold.noteLoaded(tile, forKey: "b", at: start)
        #expect(hold["a"] == nil && hold["b"] == nil)
        #expect(hold.byteCount == 0)

        _ = hold.noteDrawn(tiles(), at: start)
        _ = hold.noteLoaded(tile, forKey: "b", at: start)
        #expect(hold["b"] != nil)
    }
}
