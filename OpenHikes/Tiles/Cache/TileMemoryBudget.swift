//
//  TileMemoryBudget.swift
//  OpenHikes
//
//  How many bytes the memory tier may hold: the tiles the map was last seen
//  drawing at once, at what the largest tile costs, on top of the fixed
//  headroom the tier always had.
//
//  The ceiling used to be that headroom alone, 128 MB, argued from a phone
//  held flat, where a screenful is eight or so tiles. A tilted map shows
//  ground far past what it would flat, and asks for many more. Measured on an
//  Apple silicon Mac running the iPad app, a 1547 × 998 point map tilted to
//  35° drew 180 distinct tiles within two seconds, and an iPad Pro 13-inch
//  simulator tilted to 70° drew 304. A tile drawn from vector tiles is 512
//  pixels a side, 1 MB decoded, so the tier held 128 of them.
//
//  A tier smaller than what the map is drawing does not just miss, it loops.
//  A miss draws the square from a coarser tile, or empty where none is left
//  in memory, and reads the tile back from disk; the load's insert evicts
//  another tile that is on screen; the load redraws its rect, and MapKit's
//  redraw asks again for every tile under that rect, some of them just
//  evicted. Once each load sets off a miss, it never ends. With the tier at
//  96 MB, the same tilted Mac map standing still read about ninety tiles a
//  second from disk for as long as it was left, at 120% CPU. The squares
//  drawn empty meanwhile are the dark ones that came and went over OpenHikes
//  Terrain in 3D. With the tier at 512 MB the same view read its 180 tiles
//  once and went quiet.
//
//  So the ceiling follows the map: the most tiles it drew within one measure
//  and the one before it, among the views of the last thirty seconds of
//  drawing new ground, on top of the 128 MB, and never more than an eighth
//  of the device's memory. `NSCache` still evicts under memory pressure, so
//  this is a ceiling and not a reservation, as the headroom always was.
//
//  Three things are not a smaller view, and none lets the ceiling down. A
//  view whose draw calls fall either side of a measure's end is two halves
//  of one view, so a measure is judged with the one before it. A map
//  standing still redraws a tile now and then as a refresh lands, all of it
//  ground the remembered views hold, so a measure that reaches no new ground
//  is a redraw and is not remembered. And Apple's map draws no tiles at all,
//  so the map forgets the tiles drawn when it takes its overlay off
//  (``TileMemoryBudget/forgetDrawnTiles()``), as it does for another map.
//

import Foundation

/// The memory tier's byte ceiling, fitted to the tiles the map is drawing.
///
/// A value, so a suite drives it with instants of its own. ``TileCache``
/// holds one behind a lock, and applies each limit it answers to the tier.
nonisolated struct TileMemoryBudget: Sendable {
    /// How long one measure of the tiles drawn runs. MapKit drew a whole
    /// tilted view inside one, on the Mac and on the iPad, and a view is
    /// judged over its measure and the one before, so a view drawn across a
    /// measure's end is still counted whole.
    static let measureLength: Duration = .seconds(2)

    /// How many views the ceiling remembers: thirty seconds of drawing new
    /// ground.
    ///
    /// Counted in views, not in time, and a view is remembered only when it
    /// reaches ground the remembered ones do not hold. A map standing still
    /// draws nothing, or a tile of its own view now and then as a refresh
    /// lands, so it keeps the ceiling its view needed however long it
    /// stands. A map brought back flat and small over the same ground keeps
    /// it too, until it is panned. One panned to new ground lets the
    /// ceiling down once it has drawn this many measures of it.
    ///
    /// Letting it down too early costs one wave of reads, not the loop: the
    /// ceiling rises in the draw call that asks for the view again, before
    /// the loads of what it missed land.
    static let rememberedMeasures = 15

    /// The bytes held whatever the map is drawing: the zoom either side of
    /// the one being read, and the ground just panned away from.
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
    /// The views remembered, oldest first: each the tiles of a measure and
    /// the one before it, kept whole so a later measure can be asked whether
    /// it reached any ground they do not hold.
    private var views: [Set<String>] = []
    /// The most tiles any of ``views`` holds.
    private var viewsPeak = 0
    /// What the largest tile admitted costs decoded. The largest rather
    /// than the latest, because the Map Modes previews admit the raster
    /// maps' 256 KB tiles beside the map's 1 MB ones.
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

    /// Records the tiles one draw call painted, or would have, each named by
    /// the key it is held under, and answers the limit if it moved.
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

    /// Ends the measure under way: remembers it, with the one before it, as
    /// a view if it reached ground no remembered view holds, and starts the
    /// next with it as the one before.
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

    /// Lets go of every tile and view recorded, for a map whose tiles are no
    /// longer drawn, and answers the limit: the headroom alone. The price of
    /// a tile stays, because it is the cache's rather than the view's.
    mutating func forgetDrawnTiles() -> Int {
        drawn.removeAll()
        drawnBefore.removeAll()
        liveTiles = 0
        measureStart = nil
        views.removeAll()
        viewsPeak = 0
        return byteLimit
    }

    /// Records the decoded cost of a tile going into the tier, and answers
    /// the limit if it moved.
    mutating func noteAdmitted(cost: Int) -> Int? {
        guard cost > tileCost else { return nil }
        let before = byteLimit
        tileCost = cost
        let after = byteLimit
        return after == before ? nil : after
    }
}
