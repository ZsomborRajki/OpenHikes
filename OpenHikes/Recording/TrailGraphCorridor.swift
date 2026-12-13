//
//  TrailGraphCorridor.swift
//  OpenHikes
//
//  The regions of the trail graph a straight line crosses: the line a drawn
//  leg is between its two points, the line a recording's lost stretch is
//  between the fixes either side of it, and each walked leg of a line whose
//  junctions are read or whose surfaces are measured
//  (`TrailGraphCorridor+Line.swift`).
//
//  Prefetching during a walk can only ever request the region a fix arrived
//  in. That is the wrong set for exactly the case that most needs a mapped
//  route: a phone in a pack, a suspended app, a wooded valley. The stretch
//  with no fixes is also the stretch no region was requested for, so the
//  matcher reaches it with nothing to route through and draws a straight line
//  — which is what a spotty recording looks like from the far side. A drawn
//  leg is the same problem with a different cause: two taps name the regions
//  they are in, and the path between them may run through one neither is
//  in. See ``OverpassTrailLegRouter``.
//
//  ## Walked through the grid, never sampled
//
//  A region is a tile of the slippy map at
//  ``TrailGraphSquareGrid/regionZoom``, a square in Web Mercator, so a line
//  straight in Mercator crosses them as a walk through the grid visits them:
//  from the start's tile into whichever neighbour the line reaches next,
//  across a column's edge or a row's, until the end's tile. That names every
//  region the line runs through and no other, for one comparison a region.
//
//  It used to put a point every 2 km along the line and name the regions the
//  points fell in, on the argument that a region is wider than that. No
//  interval can promise it. A line that clips a region at its corner is
//  inside it for as short a stretch as you like, and a line shorter than the
//  interval got no point at all: the leg from 0.003°, −0.007° to −0.004°,
//  0.003° is 1.36 km, runs from the north-west to the south-east of the four
//  regions meeting on the equator at Greenwich, and spends a quarter of its
//  length in the south-west one, which no sample named. A path through that
//  region was drawn as *no mapped path here*, and the maker kept the answer.
//
//  A line through the point where four regions meet goes on into the
//  diagonal one, because it touches the other two at that point and crosses
//  neither. A line along an edge is in the regions its points are in, as
//  ``TrailGraphRegion/init(containing:zoom:)`` places them: on the edge, the
//  region east or south of it.
//
//  ## A point in each, and the ends' named last
//
//  What a provider is handed is coordinates
//  (``TrailGraphProviding/prefetch(around:)``,
//  ``TrailGraphProviding/cachedGraph(covering:)``), so each region is named
//  by its middle, which no rounding can move out of it. The two regions the
//  ends are in are left out of the middles, so that a cap is spent on what
//  nothing else names: a leg's router hands its two taps beside them. A lost
//  stretch hands its two fixes after every stretch's middles, because a fix
//  in a dead zone arrived with no signal and fetched nothing, and a stretch
//  that runs through no other region would download nothing at Stop.
//
//  ## The short way round, and bounded
//
//  A line from 179.98° to −179.98° is 4.5 km across the antimeridian, not a
//  lap of the world through Greenwich, so the walk goes the short way
//  (``Mercator/unitXOffset(from:to:)``) and wraps its columns onto the map.
//  And every walk stops at a cap, so a corrupt pair of fixes on opposite
//  sides of the world costs as many steps as the cap and no more.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum TrailGraphCorridor {
    /// Ceiling on the regions one stretch names between its two fixes, so a
    /// corrupt pair on opposite sides of the world cannot become an
    /// unbounded walk.
    /// Those a downloaded area holds are read off the device, up to
    /// ``TrailGraphProviding/maximumAssembledRegions`` of them; of the others,
    /// fewer are downloaded, by ``maximumGapRegions``, and the rest are read
    /// from the cache, if they are in it, for the graph the recording is
    /// matched against.
    static let maximumRegionsPerGap = 32

    /// Highest number of regions one recording will download to close its
    /// gaps. Deliberately below ``TrailGraphProviding/maximumPrefetchRegions``,
    /// because unlike a hike being opened for analysis this runs while the
    /// hiker waits for Stop to finish. A region a downloaded area holds is
    /// read off the device instead, and is not one of them.
    static let maximumGapRegions = 8

    /// A point in each region the stretches `points` lost their fixes across
    /// run through: every stretch's regions between its two fixes, and then
    /// the fixes themselves, and nothing else.
    ///
    /// The fixes come last, not never. The recorder asked for each fix's
    /// region as the fix arrived, but the fixes either side of a dead zone
    /// are the ones most likely to have arrived with no signal, and a region
    /// the graph lacks at a stretch's end leaves the stretch straight. Last,
    /// because the download is capped (``maximumGapRegions``) and a region
    /// the recording did fetch costs it no request, while nothing else names
    /// the regions between.
    ///
    /// Empty for a recording that never dropped a fix, which is what keeps the
    /// download this feeds off the path of an ordinary hike.
    static func coordinates(
        bridging points: [RecordingPoint]
    ) -> [CLLocationCoordinate2D] {
        var between: [CLLocationCoordinate2D] = []
        var ends: [CLLocationCoordinate2D] = []
        for (from, to) in points.adjacentPairs() where TrailMatcher.isGap(from: from, to: to) {
            between += regionCenters(between: from.coordinate, and: to.coordinate, limit: maximumRegionsPerGap)
            ends += [from.coordinate, to.coordinate]
        }
        return between + ends
    }

    /// The middle of each region the straight line from `start` to `end`
    /// runs through, but the two its ends are in, in the order the line
    /// reaches them and at most `limit`: what a drawn leg and a lost stretch
    /// both hand a provider beside their ends.
    static func regionCenters(
        between start: CLLocationCoordinate2D,
        and end: CLLocationCoordinate2D,
        limit: Int
    ) -> [CLLocationCoordinate2D] {
        let zoom = TrailGraphSquareGrid.regionZoom
        // Two more than the limit, for the ends' own regions to be left out.
        let crossed = regions(from: start, to: end, limit: limit + 2, zoom: zoom)
        // The walk begins in the start's region, and names none for an end
        // that is not a place.
        guard limit > 0, let first = crossed.first else { return [] }
        let ends: Set = [first, TrailGraphRegion(containing: end, zoom: zoom)]
        return crossed
            .filter { !ends.contains($0) }
            .prefix(limit)
            .map { SlippyTileMath.center(z: $0.zoom, x: $0.x, y: $0.y) }
    }

    /// Whether the straight line from `start` to `end` runs through more
    /// than `limit` regions, its ends' own counted.
    ///
    /// What a drawn leg is asked before it is routed: a provider fetches no
    /// more regions for one route than its cap and skips the rest, and the
    /// end's region is handed last, so a leg routed over the regions that
    /// fit would lack the ground its end stands on, and *no mapped path here*
    /// would be an answer about ground nobody looked at. See
    /// ``OverpassTrailLegRouter``.
    static func runsThroughMoreRegions(
        than limit: Int,
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> Bool {
        // One more than the limit, to tell a line that fits from one that
        // does not.
        regions(from: start, to: end, limit: limit + 1).count > limit
    }

    /// The distinct regions `coordinates` fall in, in first-seen order and
    /// capped at `limit`, paired with a coordinate inside each.
    ///
    /// Returns coordinates rather than regions because that is what
    /// ``TrailGraphProviding/prefetch(around:)`` takes — a provider that keys
    /// its cache differently, or not at all, stays free to.
    static func prefetchCoordinates(
        for coordinates: [CLLocationCoordinate2D],
        provider: any TrailGraphProviding,
        limit: Int = maximumGapRegions
    ) -> [CLLocationCoordinate2D] {
        provider.firstCoordinatePerRegion(in: coordinates, limit: limit)
    }
}

// MARK: - The walk

nonisolated extension TrailGraphCorridor {
    /// Every region at `zoom` the straight line in Web Mercator from `start`
    /// to `end` runs through, each once, in the order it reaches them: the
    /// start's first and the end's last, unless `limit` stops the walk before
    /// it. Empty for an end that is not a place on the map.
    ///
    /// The line is followed in tiles, a column running on past the map's
    /// edge so that a line across the antimeridian is one straight piece. At
    /// each step it goes into the next column or the next row, whichever
    /// edge the line reaches first, and into both at once where it reaches a
    /// corner. The first and last regions are the ends' own, worked out as a
    /// provider does, and each step only moves toward them, so the walk ends
    /// there whatever the rounding of the line in between.
    static func regions(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        limit: Int,
        zoom: Int = TrailGraphSquareGrid.regionZoom
    ) -> [TrailGraphRegion] {
        guard limit > 0, isOnTheMap(start), isOnTheMap(end) else { return [] }
        let count = 1 << zoom
        let first = TrailGraphRegion(containing: start, zoom: zoom)
        let last = TrailGraphRegion(containing: end, zoom: zoom)
        let line = TileLine(from: start, to: end, zoom: zoom)
        // The start's column before it is wrapped, so that the line's own
        // x is in it.
        var column = Int(floor(line.startX))
        var row = first.y
        let lastColumn = column + columnsEast(from: first.x, to: last.x, count: count, heading: line.deltaX)
        var regions = [first]
        while regions.count < limit, column != lastColumn || row != last.y {
            let nextColumn = column == lastColumn
                ? .infinity
                : line.reachesColumnEdge(column < lastColumn ? column + 1 : column)
            let nextRow = row == last.y
                ? .infinity
                : line.reachesRowEdge(row < last.y ? row + 1 : row)
            // Written so that a fraction that is not a number still moves the
            // walk on: an axis with somewhere left to go steps unless the
            // other's edge is certainly nearer.
            if column != lastColumn, !(nextRow < nextColumn) { column += column < lastColumn ? 1 : -1 }
            if row != last.y, !(nextColumn < nextRow) { row += row < last.y ? 1 : -1 }
            regions.append(TrailGraphRegion(zoom: zoom, x: SlippyTileMath.wrap(column, to: count), y: row))
        }
        return regions
    }

    /// Columns from `first` east to `last`, the short way round: negative
    /// for a line that runs west. A line exactly half the world long goes
    /// the way it is `heading`.
    private static func columnsEast(from first: Int, to last: Int, count: Int, heading: Double) -> Int {
        let east = SlippyTileMath.wrap(last - first, to: count)
        if east * 2 < count { return east }
        if east * 2 > count || heading < 0 { return east - count }
        return east
    }

    /// Whether a coordinate names a place: a latitude and a longitude in
    /// range, which rules out every value that is not a number.
    private static func isOnTheMap(_ coordinate: CLLocationCoordinate2D) -> Bool {
        (-90...90).contains(coordinate.latitude) && (-180...180).contains(coordinate.longitude)
    }
}

/// The straight line in Web Mercator from one coordinate to another,
/// measured in tiles of one zoom, and how far along it each edge of the grid
/// is.
nonisolated private struct TileLine {
    let startX: Double
    let startY: Double
    /// East, the short way round, so it may run on past the map's edge.
    let deltaX: Double
    /// South, as the map's rows count.
    let deltaY: Double

    init(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, zoom: Int) {
        let side = Double(1 << zoom)
        let startUnitX = Mercator.unitX(longitude: start.longitude)
        startX = startUnitX * side
        startY = Mercator.unitY(latitude: start.latitude) * side
        deltaX = Mercator.unitXOffset(from: startUnitX, to: Mercator.unitX(longitude: end.longitude)) * side
        deltaY = Mercator.unitY(latitude: end.latitude) * side - startY
    }

    /// How far along the line, from 0 at its start to 1 at its end, it
    /// reaches the edge at the west of `column`.
    func reachesColumnEdge(_ column: Int) -> Double {
        (Double(column) - startX) / deltaX
    }

    /// How far along the line it reaches the edge at the north of `row`.
    func reachesRowEdge(_ row: Int) -> Double {
        (Double(row) - startY) / deltaY
    }
}

// MARK: - Neighbouring regions

nonisolated extension TrailGraphProviding {
    /// A coordinate inside each of the eight regions surrounding the one
    /// containing `coordinate`.
    ///
    /// This is the only way a graph reaches the disk *before* it is needed.
    /// The per-fix prefetch requests the region a fix arrived in, which is one
    /// region too late for a boundary crossed while the app was suspended, and
    /// no use whatsoever once the connection is gone — the walk into the dead
    /// zone is exactly when the download can no longer be made.
    ///
    /// Rows are clamped and columns wrapped, because latitude is bounded and
    /// longitude is not: there is no region north of the top row, but there is
    /// one west of column zero.
    ///
    /// Empty for a provider with no regions to speak of — a bundled fixture
    /// covers wherever it covers, and has no neighbours to fetch.
    func neighboringRegionCoordinates(
        around coordinate: CLLocationCoordinate2D
    ) -> [CLLocationCoordinate2D] {
        guard let region = region(containing: coordinate) else { return [] }
        let count = 1 << region.zoom
        var result: [CLLocationCoordinate2D] = []
        for deltaY in -1...1 {
            let row = region.y + deltaY
            guard row >= 0, row < count else { continue }
            for deltaX in -1...1 where deltaX != 0 || deltaY != 0 {
                result.append(
                    Self.regionCenter(
                        zoom: region.zoom,
                        x: SlippyTileMath.wrap(region.x + deltaX, to: count),
                        y: row
                    )
                )
            }
        }
        return result
    }

    /// The centre of a region's slippy tile (``SlippyTileMath/center(z:x:y:)``).
    static func regionCenter(
        zoom: Int,
        x: Int,
        y: Int
    ) -> CLLocationCoordinate2D {
        SlippyTileMath.center(z: zoom, x: x, y: y)
    }
}
