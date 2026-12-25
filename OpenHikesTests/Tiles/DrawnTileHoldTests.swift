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
        _ = hold.hold(tiles("a"), at: start)
        _ = hold.hold(tiles("b"), at: start + Self.measure)
        #expect(hold["a"] != nil)

        let released = hold.hold(tiles("c"), at: start + Self.measure * 2)

        #expect(released.count == 1)
        #expect(hold["a"] == nil)
        #expect(hold["b"] != nil && hold["c"] != nil)
        #expect(hold.byteCount == 2 * tile.byteCost)
    }

    @Test("a tile drawn again stays, however long the map stands still between")
    func drawnAgainStays() {
        var hold = hold()
        for minute in 0..<5 {
            _ = hold.hold(tiles("a"), at: start + .seconds(60 * minute))
            #expect(hold["a"] != nil)
        }
        #expect(hold.byteCount == tile.byteCost, "and is counted once")
    }

    @Test("a tile that is read stays, though no draw call names it")
    func readStays() {
        var hold = hold()
        _ = hold.hold(tiles("a", "b"), at: start)

        for turn in 1...4 {
            _ = hold.read("a")
            _ = hold.hold(tiles("c"), at: start + Self.measure * turn)
        }

        #expect(hold["a"] != nil)
        #expect(hold["b"] == nil)
        #expect(hold.byteCount == 2 * tile.byteCost)
    }

    @Test("no more is held than the ceiling, and the view before goes first")
    func staysUnderTheCeiling() {
        var hold = hold(ofTiles: 2)
        _ = hold.hold(tiles("a"), at: start)

        _ = hold.hold(tiles("b", "c"), at: start + Self.measure)

        #expect(hold["a"] == nil)
        #expect(hold["b"] != nil && hold["c"] != nil)
        #expect(hold.byteCount == 2 * tile.byteCost)
    }

    /// Kept out, it would be loaded again by its own redraw until the measure
    /// was over.
    @Test("a view that does not fit beside the one just left is held in its place")
    func newViewIsHeldWithinAMeasure() {
        var hold = hold(ofTiles: 2)
        _ = hold.hold(tiles("a", "b"), at: start)

        _ = hold.hold(tiles("c"), at: start)
        _ = hold.hold(tiles("d"), at: start)

        #expect(hold["a"] == nil && hold["b"] == nil)
        #expect(hold["c"] != nil && hold["d"] != nil)
        #expect(hold.byteCount == 2 * tile.byteCost)
    }

    @Test("letting go of every tile starts a round")
    func releaseAllStartsARound() {
        var hold = hold()
        _ = hold.hold(tiles("a"), at: start)
        let round = hold.round

        hold.releaseAll()

        #expect(hold["a"] == nil)
        #expect(hold.byteCount == 0)
        #expect(hold.round != round)
    }
}
