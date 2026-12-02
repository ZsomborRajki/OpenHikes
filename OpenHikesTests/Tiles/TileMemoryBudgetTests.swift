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

    /// A map left tilted draws a tile now and then: a refresh landing, a
    /// retry coming due. Each of those starts a measure of one tile, and none
    /// of them may let the view's tiles go while they are on screen.
    @Test("a map standing still keeps what its view needed through a redraw now and then")
    func standingStillKeepsTheView() {
        var budget = Self.budget()
        var now = ContinuousClock.now
        _ = budget.noteDrawn(Self.keys(0..<Self.tiltedView), at: now)

        for _ in 0..<TileMemoryBudget.rememberedMeasures {
            now += .seconds(600)
            _ = budget.noteDrawn(Self.keys(0..<1), at: now)
            #expect(budget.byteLimit == Self.holding(Self.tiltedView))
        }
    }

    @Test("after thirty seconds of drawing a smaller view, the ceiling comes down to it")
    func comesDownAfterThirtySecondsOfDrawing() {
        var budget = Self.budget()
        var now = ContinuousClock.now
        _ = budget.noteDrawn(Self.keys(0..<Self.tiltedView), at: now)

        // Each call is one measure later. The tilted view's measure is
        // remembered for fifteen of them, and let go at the sixteenth.
        for _ in 0..<TileMemoryBudget.rememberedMeasures {
            now += TileMemoryBudget.measureLength
            _ = budget.noteDrawn(Self.keys(0..<20), at: now)
            #expect(budget.byteLimit == Self.holding(Self.tiltedView))
        }
        now += TileMemoryBudget.measureLength
        #expect(budget.noteDrawn(Self.keys(0..<20), at: now) == Self.holding(20))
    }
}
