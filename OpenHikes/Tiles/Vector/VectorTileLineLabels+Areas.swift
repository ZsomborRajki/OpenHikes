//
//  VectorTileLineLabels+Areas.swift
//  OpenHikes
//
//  A protected area's name along the inside of its edge, as OpenStreetMap Carto
//  writes one from zoom 13 once the area covers 192,000 square pixels
//  (`protected-areas-text` in `admin.mss`). It stays on the area's side of the
//  edge however it reads, so two areas that share an edge are named on either
//  side of it.
//
//  Carto spaces the names along the whole edge, which no tile here sees, so a
//  name stands where the edge crosses a grid laid over the world, as a road's
//  number does (`VectorTileShields`), and the tiles on either side of a seam
//  agree (``edgeCrossings(of:origin:every:clearance:)``).
//
//  The archive cuts an area along a square its buffer outside its tile. That
//  cut is no edge of the area, so a ring's sides along it are not named. The
//  rest of the buffer's stretch is: an edge just outside the tile has its name
//  10 pixels inside. A ring keeps the archive's winding, the area on its right.
//

import Algorithms
import CoreGraphics
import Foundation
import RealModule

nonisolated extension VectorTileLineLabels {
    /// Carto names a protected area along its edge from this zoom.
    static let areaEdgeZ = 13
    /// The zoom the extras give every protected area its size and its names at,
    /// however small: the deepest zoom every offline download holds, which
    /// deeper ones are then drawn from.
    static let areaEdgeEveryAreaZ = 14
    /// The least size of an area named along its edge, in the square pixels
    /// of a 256-pixel tile at the zoom drawn: Carto's `way_pixels`.
    static let areaEdgeSize: Double = 192_000
    /// How far outside its tile the archive cuts a protected area, in the
    /// pixels of a 256-pixel tile: the extras' `buffer` for the layer.
    static let areaEdgeBuffer: CGFloat = 8
    /// The extras' kind for aboriginal lands, drawn brown where every other
    /// protected area is green.
    static let aboriginalLandsKind = "aboriginal_lands"

    /// The edges of the protected areas `reading` names at its zoom: the
    /// stretches of each large enough area's rings between the archive's cuts.
    /// The size is read at the zoom drawn, which can be deeper than the
    /// archive's.
    static func areaEdges(in reading: VectorTileReading, language: String) -> [NamedLine] {
        guard reading.target.z >= areaEdgeZ else { return [] }
        let layerName = VectorTileRasterizer.protectedAreasLayer
        let geometry = reading.geometry(of: layerName)
        let buffer = geometry.frame.width * areaEdgeBuffer / VectorTileRasterizer.styleTileSize
        let cut = geometry.frame.insetBy(dx: -buffer, dy: -buffer)
        let scale = pow(4, Double(reading.target.z))
        return reading.features(in: layerName, type: .polygon).flatMap { feature, _ -> [NamedLine] in
            guard let size = feature.number(VectorTilePoints.sizeKey),
                  size * scale > areaEdgeSize,
                  let name = VectorTileLabels.name(of: feature, language: language)
            else { return [] }
            let category: VectorTileLabelStyle.LineCategory = feature.string("kind") == aboriginalLandsKind
                ? .aboriginalLands
                : .protectedArea
            return geometry.lines(of: feature).flatMap { ring in
                // Half a step of the archive's grid: the cut lies on it.
                stretches(of: ring, cutAlong: cut, within: geometry.scale / 2).map { points in
                    NamedLine(category: category, name: name, points: points)
                }
            }
        }
    }

    /// Where along `path` a name `width` wide is tried, on a line each tile
    /// sees only a stretch of: at its
    /// ``edgeCrossings(of:origin:every:clearance:)``. Each mark may slide by
    /// `step` either way, no further than a quarter of `spacing`. Marks stand
    /// far enough apart that two names stand at least `apart` from each other
    /// however each slid, in one tile or either side of a seam.
    static func marks(
        along path: MeasuredPath,
        origin: CGPoint,
        every spacing: CGFloat,
        apart: CGFloat,
        width: CGFloat,
        step: CGFloat
    ) -> [Mark] {
        guard width <= path.length, spacing > 0, step > 0 else { return [] }
        let reach = spacing / 4
        let slides = slides(by: step, upTo: reach)
        let fits = (width / 2)...(path.length - width / 2)
        let crossings = edgeCrossings(of: path.points, origin: origin, every: spacing, clearance: apart + 2 * reach)
        return crossings.compactMap { crossing in
            let spots = slides.map { crossing.distance + $0 }.filter(fits.contains)
            return spots.isEmpty ? nil : Mark(distance: crossing.distance, spots: spots, crossing: crossing)
        }
    }

    /// Where along `points` a name may stand: the crossings of a grid laid over
    /// the world, `spacing` apart with `origin` the picture's corner on it,
    /// less two kinds.
    ///
    /// - A crossing with two more of the same grid line within `clearance`
    ///   along the line: the edge runs along that grid line, back and forth
    ///   across it. A ring that crosses one and back keeps both.
    /// - A crossing of a line across the map nearer than `clearance` to one of
    ///   a line down it: near a corner of the grid, two tiles either side of a
    ///   seam would each name one.
    ///
    /// Past its ends the line is taken to run straight on, so a tile gives way
    /// to a crossing just beyond its stretch, as the tile that holds it names
    /// it. An edge that turns there can still be named on both sides of a seam.
    ///
    /// Each grid line's crossings come in order along the line, so each rule
    /// asks only the nearest ones: a boundary that follows a grid line crosses
    /// it again and again, and asking every one about every other is quadratic.
    static func edgeCrossings(
        of points: [CGPoint],
        origin: CGPoint,
        every spacing: CGFloat,
        clearance: CGFloat
    ) -> [VectorTileShields.GridCrossing] {
        let sides = points.adjacentPairs().filter { $0.0 != $0.1 }
        guard let first = sides.first, let last = sides.last else { return [] }
        let before = point(from: first.1, through: first.0, on: clearance)
        let after = point(from: last.0, through: last.1, on: clearance)
        let length = Self.length(of: points)
        let all = VectorTileShields.gridCrossings(of: [before] + points + [after], origin: origin, every: spacing)
            .map { VectorTileShields.GridCrossing(distance: $0.distance - clearance, isDown: $0.isDown, line: $0.line) }
        var alongGridLine = Array(repeating: false, count: all.count)
        for indices in Dictionary(grouping: all.indices, by: { GridLine(all[$0]) }).values {
            let crowded = crowded(indices.lazy.map { all[$0].distance }, within: clearance)
            for (index, isCrowded) in zip(indices, crowded) {
                alongGridLine[index] = isCrowded
            }
        }
        let clean = all.indices.filter { !alongGridLine[$0] }.map { all[$0] }
        let downs = clean.filter(\.isDown).map(\.distance)
        return clean.filter { crossing in
            guard crossing.distance >= 0, crossing.distance < length else { return false }
            return crossing.isDown || !hasNeighbor(of: crossing.distance, among: downs, within: clearance)
        }
    }

    /// Which of `distances`, one grid line's crossings in order, have two more
    /// within `clearance`. Those stand next to it, so the two nearest on each
    /// side decide.
    static func crowded<Distances: RandomAccessCollection<CGFloat>>(
        _ distances: Distances,
        within clearance: CGFloat
    ) -> [Bool] where Distances.Index == Int {
        let places = distances.startIndex..<distances.endIndex
        return places.map { place in
            let distance = distances[place]
            func isNear(_ offset: Int) -> Bool {
                places.contains(place + offset) && abs(distances[place + offset] - distance) < clearance
            }
            return isNear(-2) || isNear(2) || isNear(-1) && isNear(1)
        }
    }

    /// Whether any of `sorted` stands within `clearance` of `distance`. Only
    /// the nearest on either side can.
    static func hasNeighbor<Distances: RandomAccessCollection<CGFloat>>(
        of distance: CGFloat,
        among sorted: Distances,
        within clearance: CGFloat
    ) -> Bool where Distances.Index == Int {
        let places = sorted.startIndex..<sorted.endIndex
        let next = sorted.partitioningIndex { $0 >= distance }
        return [next - 1, next].contains { place in
            places.contains(place) && abs(sorted[place] - distance) < clearance
        }
    }

    /// How far a name may slide from its mark, nearest first: not at all,
    /// then `step` either way, and on by `step` as far as `reach`.
    static func slides(by step: CGFloat, upTo reach: CGFloat) -> [CGFloat] {
        stride(from: step, through: reach, by: step).reduce(into: [0]) { slides, slide in
            slides += [slide, -slide]
        }
    }

    /// The stretches of the closed `ring` between its sides along the archive's
    /// `cut`. A side lies along the cut where both its ends lie on one of the
    /// square's sides, to `tolerance`. A stretch that runs on across the ring's
    /// first point is one stretch, and a ring the cut leaves whole is one back
    /// to its start.
    static func stretches(of ring: [CGPoint], cutAlong cut: CGRect, within tolerance: CGFloat) -> [[CGPoint]] {
        guard let start = ring.first, ring.count > 2 else { return [] }
        var stretches: [[CGPoint]] = []
        var current: [CGPoint] = []
        for (from, to) in (ring + [start]).adjacentPairs() {
            if runs(from: from, to: to, along: cut, within: tolerance) {
                if current.count > 1 { stretches.append(current) }
                current = []
            } else {
                if current.isEmpty { current = [from] }
                current.append(to)
            }
        }
        if current.count > 1 { stretches.append(current) }
        if stretches.count > 1, let last = stretches.last, last.last == stretches[0].first {
            stretches[0] = last + stretches[0].dropFirst()
            stretches.removeLast()
        }
        return stretches
    }

    /// The grid line a crossing is of.
    private struct GridLine: Hashable {
        let isDown: Bool
        let line: CGFloat

        init(_ crossing: VectorTileShields.GridCrossing) {
            isDown = crossing.isDown
            line = crossing.line
        }
    }

    /// Whether the side from `from` to `to` lies along one of `cut`'s sides.
    /// Never for one that is not finite: `isApproximatelyEqual` calls two equal
    /// infinities equal.
    private static func runs(from: CGPoint, to: CGPoint, along cut: CGRect, within tolerance: CGFloat) -> Bool {
        let lines: [(CGFloat, CGFloat, CGFloat)] = [
            (from.x, to.x, cut.minX), (from.x, to.x, cut.maxX),
            (from.y, to.y, cut.minY), (from.y, to.y, cut.maxY),
        ]
        return lines.contains { from, to, line in
            guard from.isFinite, to.isFinite, line.isFinite else { return false }
            return from.isApproximatelyEqual(to: line, absoluteTolerance: tolerance)
                && to.isApproximatelyEqual(to: line, absoluteTolerance: tolerance)
        }
    }

    /// The point `distance` on from `end` along the straight line from
    /// `start` through it.
    private static func point(from start: CGPoint, through end: CGPoint, on distance: CGFloat) -> CGPoint {
        let run = hypot(end.x - start.x, end.y - start.y)
        return CGPoint(
            x: end.x + (end.x - start.x) / run * distance,
            y: end.y + (end.y - start.y) / run * distance
        )
    }
}
