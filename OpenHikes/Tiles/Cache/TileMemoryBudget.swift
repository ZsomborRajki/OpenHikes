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
//  So the ceiling follows the map: the most tiles it drew within one measure,
//  over the last thirty seconds of drawing, on top of the 128 MB, and never
//  more than an eighth of the device's memory. `NSCache` still evicts under
//  memory pressure, so this is a ceiling and not a reservation, as the
//  headroom always was.
//

import Foundation

/// The memory tier's byte ceiling, fitted to the tiles the map is drawing.
///
/// A value, so a suite drives it with instants of its own. ``TileCache``
/// holds one behind a lock, and applies each limit it answers to the tier.
nonisolated struct TileMemoryBudget: Sendable {
    /// How long one measure of the tiles drawn at once runs. MapKit drew a
    /// whole tilted view inside one, on the Mac and on the iPad.
    static let measureLength: Duration = .seconds(2)

    /// How many finished measures the ceiling remembers: thirty seconds of
    /// drawing.
    ///
    /// Counted in drawing, not in time. A map standing still draws nothing,
    /// or a tile now and then as a refresh lands, so it keeps the ceiling its
    /// view needed rather than losing it while the tiles are on screen. A
    /// map brought back flat and small lets the ceiling down once it has
    /// drawn for this long.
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
    private var measureStart: ContinuousClock.Instant?
    /// How many tiles each remembered measure drew, oldest first.
    private var finished: [Int] = []
    /// The largest of ``finished``.
    private var finishedPeak = 0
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
        let tiles = max(drawn.count, finishedPeak)
        return min(ceiling, headroom + tiles * tileCost)
    }

    /// Records the tiles one draw call painted, or would have, each named by
    /// the key it is held under, and answers the limit if it moved.
    mutating func noteDrawn(_ keys: some Sequence<String>, at now: ContinuousClock.Instant) -> Int? {
        let before = byteLimit
        if let start = measureStart, start.duration(to: now) >= Self.measureLength {
            finished.append(drawn.count)
            if finished.count > Self.rememberedMeasures { finished.removeFirst() }
            finishedPeak = finished.max() ?? 0
            drawn.removeAll(keepingCapacity: true)
            measureStart = now
        } else if measureStart == nil {
            measureStart = now
        }
        drawn.formUnion(keys)
        let after = byteLimit
        return after == before ? nil : after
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
