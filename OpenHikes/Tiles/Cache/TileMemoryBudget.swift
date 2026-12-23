//
//  TileMemoryBudget.swift
//  OpenHikes
//
//  How many bytes the memory tier may hold: the tiles the map was last seen
//  drawing at once, at what the largest costs, on top of a fixed headroom.
//
//  A tier smaller than what the map is drawing does not just miss, it loops.
//  Each tile loaded evicts another on screen, and its redraw asks for that one
//  again: a tilted map standing still read ninety tiles a second from disk, at
//  120% CPU, with a tier of 96 MB. A tilted map in a big window draws 180 to
//  300 tiles of 1 MB, where a phone held flat draws eight or so.
//
//  Three things are not a smaller view, and none lets the ceiling down: a view
//  whose draw calls fall either side of a measure's end, so a measure is judged
//  with the one before it; a map standing still, whose redraws reach no new
//  ground; and Apple's map, which draws no tiles, so taking the overlay off is
//  said outright (``TileMemoryBudget/forgetDrawnTiles()``).
//

import Foundation

/// The memory tier's byte ceiling, fitted to the tiles the map is drawing. A
/// value, so a suite drives it with instants of its own.
nonisolated struct TileMemoryBudget: Sendable {
    /// How long one measure of the tiles drawn runs. MapKit draws a whole
    /// tilted view inside one.
    static let measureLength: Duration = .seconds(2)

    /// How many views the ceiling remembers: thirty seconds of drawing new
    /// ground. Counted in views, not in time, so a map standing still keeps the
    /// ceiling its view needed.
    ///
    /// Letting it down too early costs one wave of reads and not the loop: the
    /// ceiling rises in the draw call that asks for the view again, before its
    /// loads land.
    static let rememberedMeasures = 15

    /// The bytes held whatever the map is drawing.
    let headroom: Int

    /// The most the tier may hold, however many tiles the map draws.
    let ceiling: Int

    /// The tiles drawn since ``measureStart``.
    private var drawn: Set<String> = []
    /// The tiles the measure before it drew.
    private var drawnBefore: Set<String> = []
    /// How many tiles ``drawn`` and ``drawnBefore`` hold between them.
    private var liveTiles = 0
    private var measureStart: ContinuousClock.Instant?
    /// The views remembered, oldest first: each the tiles of a measure and the
    /// one before it.
    private var views: [Set<String>] = []
    /// The most tiles any of ``views`` holds.
    private var viewsPeak = 0
    /// What the largest tile admitted costs decoded. Not the latest, because
    /// the Map Modes previews admit 256 KB tiles beside the map's 1 MB ones.
    private var tileCost = 0

    init(headroom: Int, ceiling: Int) {
        self.headroom = headroom
        self.ceiling = max(headroom, ceiling)
    }

    /// The limit the tier is held to now.
    var byteLimit: Int {
        let tiles = max(liveTiles, viewsPeak)
        return min(ceiling, headroom + tiles * tileCost)
    }

    /// Records the tiles one draw call painted, or missed, and answers the
    /// limit if it moved.
    mutating func noteDrawn(_ keys: some Sequence<String>, at now: ContinuousClock.Instant) -> Int? {
        let before = byteLimit
        if let start = measureStart, start.duration(to: now) >= Self.measureLength {
            finishMeasure()
            measureStart = now
        } else if measureStart == nil {
            measureStart = now
        }
        for key in keys where drawn.insert(key).inserted && !drawnBefore.contains(key) {
            liveTiles += 1
        }
        let after = byteLimit
        return after == before ? nil : after
    }

    /// Ends the measure under way, remembering it as a view if it reached
    /// ground no remembered view holds.
    private mutating func finishMeasure() {
        let view = drawnBefore.union(drawn)
        let reachesNewGround = view.contains { key in !views.contains { $0.contains(key) } }
        if reachesNewGround {
            views.append(view)
            if views.count > Self.rememberedMeasures { views.removeFirst() }
            viewsPeak = views.map(\.count).max() ?? 0
        }
        drawnBefore = drawn
        drawn.removeAll(keepingCapacity: true)
        liveTiles = drawnBefore.count
    }

    /// Lets go of every tile and view recorded, and answers the limit: the
    /// headroom alone. The price of a tile stays, because it is the cache's.
    mutating func forgetDrawnTiles() -> Int {
        drawn.removeAll()
        drawnBefore.removeAll()
        liveTiles = 0
        measureStart = nil
        views.removeAll()
        viewsPeak = 0
        return byteLimit
    }

    /// Records the decoded cost of a tile going into the tier, and answers the
    /// limit if it moved.
    mutating func noteAdmitted(cost: Int) -> Int? {
        guard cost > tileCost else { return nil }
        let before = byteLimit
        tileCost = cost
        let after = byteLimit
        return after == before ? nil : after
    }
}
