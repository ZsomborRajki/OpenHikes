//
//  TileMemoryBudgetTests.swift
//  OpenHikesTests
//
//  The memory tier's ceiling against the tiles the map draws: what it holds
//  for a view, how long it remembers one, and where it stops. The renderer's
//  half, and the loop a ceiling below the view made, are in
//  `TileRendererWorkingSetTests`.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Tile memory budget")
struct TileMemoryBudgetTests {
    private static let megabyte = 1024 * 1024
    private static let headroom = 128 * megabyte
    private static let ceiling = 1024 * megabyte
    /// What the tilted Mac map drew within two seconds.
    private static let tiltedView = 180

    private static func keys(_ range: Range<Int>) -> [String] {
        range.map { "osm_terrain/16/\(34_000 + $0)/22900" }
    }

    private static func budget(tileCost: Int = megabyte) -> TileMemoryBudget {
        var budget = TileMemoryBudget(headroom: headroom, ceiling: ceiling)
        _ = budget.noteAdmitted(cost: tileCost)
        return budget
    }

    private static func holding(_ tiles: Int, of cost: Int = megabyte) -> Int {
        headroom + tiles * cost
    }

    @Test("before the map draws, the tier holds the headroom alone")
    func startsAtTheHeadroom() {
        #expect(Self.budget().byteLimit == Self.headroom)
        #expect(TileMemoryBudget(headroom: Self.headroom, ceiling: Self.ceiling).byteLimit == Self.headroom)
    }

    /// The fix itself. Draw calls overlap, as MapKit's do, and a tile two
    /// calls painted is one tile in memory.
    @Test("a view's tiles are held on top of the headroom, each counted once")
    func holdsTheViewOnTopOfTheHeadroom() {
        var budget = Self.budget()
        let start = ContinuousClock.now

        #expect(budget.noteDrawn(Self.keys(0..<100), at: start) == Self.holding(100))
        #expect(budget.noteDrawn(Self.keys(50..<180), at: start + .milliseconds(800)) == Self.holding(180))
        // The same tiles again move nothing, and say so.
        #expect(budget.noteDrawn(Self.keys(0..<180), at: start + .milliseconds(1600)) == nil)
        #expect(budget.byteLimit == Self.holding(Self.tiltedView))
    }

    /// The Map Modes previews admit 256 KB raster tiles while the map holds
    /// 1 MB ones, and the map's must not be priced down by them.
    @Test("a tile is priced at the largest admitted")
    func pricesTheLargestTile() {
        var budget = Self.budget(tileCost: Self.megabyte / 4)
        _ = budget.noteDrawn(Self.keys(0..<Self.tiltedView), at: .now)
        #expect(budget.byteLimit == Self.holding(Self.tiltedView, of: Self.megabyte / 4))

        #expect(budget.noteAdmitted(cost: Self.megabyte) == Self.holding(Self.tiltedView))
        #expect(budget.noteAdmitted(cost: Self.megabyte / 4) == nil)
        #expect(budget.byteLimit == Self.holding(Self.tiltedView))
    }

    @Test("however much the map draws, the tier stops at the ceiling")
    func stopsAtTheCeiling() {
        var budget = Self.budget()
        #expect(budget.noteDrawn(Self.keys(0..<2000), at: .now) == Self.ceiling)

        // A ceiling below the headroom is no ceiling: the headroom stands.
        var cramped = TileMemoryBudget(headroom: Self.headroom, ceiling: Self.headroom / 2)
        _ = cramped.noteAdmitted(cost: Self.megabyte)
        _ = cramped.noteDrawn(Self.keys(0..<Self.tiltedView), at: .now)
        #expect(cramped.byteLimit == Self.headroom)
    }

    /// MapKit draws a view in many calls, and a measure's edge can fall
    /// between them. Both halves are one view, and the tier holds it whole.
    @Test("a view whose draws straddle the end of a measure is counted whole")
    func countsAViewAcrossAMeasuresEnd() {
        var budget = Self.budget()
        let start = ContinuousClock.now
        _ = budget.noteDrawn(Self.keys(0..<1), at: start)
        _ = budget.noteDrawn(Self.keys(1..<153), at: start + .milliseconds(1990))
        _ = budget.noteDrawn(Self.keys(153..<305), at: start + .milliseconds(2010))

        #expect(budget.byteLimit == Self.holding(305))
    }

    /// A map left tilted draws a tile now and then: a refresh landing, a
    /// retry coming due. Each of those starts a measure of one tile, and none
    /// of them may let the view's tiles go while they are on screen, however
    /// many there are.
    @Test("a map standing still keeps what its view needed through any number of redraws")
    func standingStillKeepsTheView() {
        var budget = Self.budget()
        var now = ContinuousClock.now
        _ = budget.noteDrawn(Self.keys(0..<Self.tiltedView), at: now)

        for redraw in 0..<(TileMemoryBudget.rememberedMeasures * 3) {
            now += .seconds(600)
            _ = budget.noteDrawn(Self.keys(redraw % Self.tiltedView..<(redraw % Self.tiltedView + 1)), at: now)
            #expect(budget.byteLimit == Self.holding(Self.tiltedView), "after \(redraw + 1) redraws")
        }
    }

    /// A smaller view is one drawn over ground the remembered views do not
    /// hold. Each measure is judged with the one before it, so a view being
    /// panned holds two measures of tiles, and the tilted view, with the
    /// first measure of new ground beside it, is remembered for two measures
    /// past the fifteen.
    @Test("after thirty seconds of drawing new ground, the ceiling comes down to it")
    func comesDownAfterThirtySecondsOfNewGround() {
        var budget = Self.budget()
        var now = ContinuousClock.now
        _ = budget.noteDrawn(Self.keys(0..<Self.tiltedView), at: now)

        let pan = 20
        for measure in 1...(TileMemoryBudget.rememberedMeasures + 1) {
            now += TileMemoryBudget.measureLength
            _ = budget.noteDrawn(Self.keys((1000 + measure * pan)..<(1000 + (measure + 1) * pan)), at: now)
            #expect(budget.byteLimit >= Self.holding(Self.tiltedView), "after \(measure) measures")
        }
        now += TileMemoryBudget.measureLength
        _ = budget.noteDrawn(Self.keys(5000..<(5000 + pan)), at: now)
        #expect(budget.byteLimit == Self.holding(2 * pan))
    }

    /// A map brought back flat over the ground it was tilted over draws only
    /// tiles it already held: no new ground, so no evidence the view shrank.
    @Test("redrawing part of the remembered view does not let it go")
    func aPartOfTheViewIsNotASmallerView() {
        var budget = Self.budget()
        var now = ContinuousClock.now
        _ = budget.noteDrawn(Self.keys(0..<Self.tiltedView), at: now)

        for _ in 0..<(TileMemoryBudget.rememberedMeasures * 2) {
            now += TileMemoryBudget.measureLength
            _ = budget.noteDrawn(Self.keys(0..<20), at: now)
        }
        #expect(budget.byteLimit == Self.holding(Self.tiltedView))
    }

    /// Apple's map draws no tiles, so nothing would ever let the tiled
    /// map's ceiling down; the map forgets it when it takes its overlay off.
    @Test("forgetting the drawn tiles brings the tier back to the headroom")
    func forgettingBringsBackTheHeadroom() {
        var budget = Self.budget()
        _ = budget.noteDrawn(Self.keys(0..<Self.tiltedView), at: .now)
        #expect(budget.forgetDrawnTiles() == Self.headroom)
        #expect(budget.byteLimit == Self.headroom)

        // The tile's price is the cache's, not the view's, and stays.
        #expect(budget.noteDrawn(Self.keys(0..<10), at: .now) == Self.holding(10))
    }
}
