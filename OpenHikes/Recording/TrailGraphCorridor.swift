//
//  TrailGraphCorridor.swift
//  OpenHikes
//
//  The regions of the trail graph a straight line crosses: a drawn leg's, a
//  recording's lost stretch's between the fixes either side of it, and each
//  walked leg of a line (`TrailGraphCorridor+Line.swift`). Naming only the
//  regions the points are in would leave out the ground in between, which is
//  where a lost stretch most needs its paths.
//
//  The grid is walked and never sampled: a line can clip a region's corner for
//  any short stretch, so no interval between samples finds every region. A
//  region is a square in Web Mercator, where the line is straight, so each
//  step goes into whichever neighbour the line reaches next.
//
//  Each region is named by its middle, which no rounding can move out of it,
//  and the ends' regions are left out, so that a cap is spent on what nothing
//  else names.
//
//  The walk goes the short way across the antimeridian and stops at a cap, so
//  that a corrupt pair of fixes costs no more than the cap.

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum TrailGraphCorridor {
    /// Ceiling on the regions one stretch names between its two fixes.
    static let maximumRegionsPerGap = 32

    /// Highest number of regions one recording will download to close its
    /// gaps. Below ``TrailGraphProviding/maximumPrefetchRegions``, because
    /// this runs while the hiker waits for Stop. A region a downloaded area
    /// holds is read off the device and is not one of them.
    static let maximumGapRegions = 8

    /// A point in each region the stretches `points` lost their fixes across
    /// run through: every stretch's regions between its two fixes, and then
    /// the fixes themselves. Empty for a recording that never dropped a fix.
    ///
    /// The fixes are named because one either side of a dead zone likely
    /// arrived with no signal and fetched nothing, and a region missing at a
    /// stretch's end leaves the stretch straight. They come last because the
    /// download is capped (``maximumGapRegions``) and nothing else names the
    /// regions between.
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

    /// The middle of each region the straight line from `start` to `end` runs
    /// through, but the two its ends are in, in the order the line reaches
    /// them and at most `limit`.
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

    /// Whether the straight line from `start` to `end` runs through more than
    /// `limit` regions, its ends' own counted.
    ///
    /// A drawn leg is asked this before it is routed, because a provider skips
    /// the regions past its cap: *no mapped path here* would then be about
    /// ground nobody looked at. See ``OverpassTrailLegRouter``.
    static func runsThroughMoreRegions(
        than limit: Int,
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> Bool {
        regions(from: start, to: end, limit: limit + 1).count > limit
    }
}

// MARK: - The walk

nonisolated extension TrailGraphCorridor {
    /// Every region at `zoom` the straight line in Web Mercator from `start`
    /// to `end` runs through, each once, in the order it reaches them, unless
    /// `limit` stops the walk. Empty for an end that is not a place on the
    /// map.
    ///
    /// A column runs on past the map's edge, so that a line across the
    /// antimeridian is one straight piece, and a line through a corner goes
    /// into the diagonal region. The first and last regions are the ends' own,
    /// worked out as a provider does, and each step only moves toward them, so
    /// the walk ends whatever the rounding in between.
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
        // The start's column before it is wrapped, so that the line's own x is
        // in it.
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

    /// Columns from `first` east to `last`, the short way round: negative for
    /// a line that runs west. A line exactly half the world long goes the way
    /// it is `heading`.
    private static func columnsEast(from first: Int, to last: Int, count: Int, heading: Double) -> Int {
        let east = SlippyTileMath.wrap(last - first, to: count)
        if east * 2 < count { return east }
        if east * 2 > count || heading < 0 { return east - count }
        return east
    }

    /// Whether a coordinate names a place, which rules out every value that is
    /// not a number.
    private static func isOnTheMap(_ coordinate: CLLocationCoordinate2D) -> Bool {
        (-90...90).contains(coordinate.latitude) && (-180...180).contains(coordinate.longitude)
    }
}

/// The straight line in Web Mercator from one coordinate to another, measured
/// in tiles of one zoom, and how far along it each edge of the grid is.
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

    /// How far along the line, from 0 at its start to 1 at its end, it reaches
    /// the edge at the west of `column`.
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
    /// containing `coordinate`. Empty for a provider with no regions.
    ///
    /// This is the only way a graph reaches the disk before it is needed: the
    /// region a fix arrives in is asked for once the hiker is there, which is
    /// too late where the connection is gone.
    ///
    /// Rows are clamped and columns wrapped, because there is no region north
    /// of the top row, but there is one west of column zero.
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
                    SlippyTileMath.center(
                        z: region.zoom,
                        x: SlippyTileMath.wrap(region.x + deltaX, to: count),
                        y: row
                    )
                )
            }
        }
        return result
    }
}
