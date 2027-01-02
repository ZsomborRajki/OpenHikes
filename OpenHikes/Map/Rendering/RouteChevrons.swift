//
//  RouteChevrons.swift
//  OpenHikes
//
//  Where the direction marks go in one tile. The line's outline and its
//  fill use the same placements. The walks between them, in map points,
//  depend on the route and its pauses alone and survive a change of zoom.
//

import MapKit
import OpenHikesData

nonisolated struct RouteChevrons {
    /// The distance already walked at each block's first vertex. A tile can
    /// start at any block and still place the marks as on the whole route.
    struct Path {
        let line: MKPolyline
        let pausedLegs: Set<Int>
        let blocks: [(block: RouteLineBlock, distance: Double)]

        init(line: MKPolyline, pausedLegs: Set<Int>) {
            self.line = line
            self.pausedLegs = pausedLegs
            let points = line.points()
            let last = line.pointCount - 1
            var distances: [(RouteLineBlock, Double)] = []
            var distance = 0.0
            RouteLineBlock.forEach(in: line) { block in
                distances.append((block, distance))
                guard block.legs.upperBound < last else { return }
                for leg in block.legs where !pausedLegs.contains(leg) {
                    let dx = points[leg + 1].x - points[leg].x
                    let dy = points[leg + 1].y - points[leg].y
                    distance += (dx * dx + dy * dy).squareRoot()
                }
            }
            blocks = distances
        }
    }

    let halfLength: Double
    let halfWidth: Double
    let strokeWidth: Double
    /// Centers outside the tile can still put a tip or a tail in it.
    let centerBounds: MKMapRect
    let marks: [RouteChevron]

    init?(on path: Path, in mapRect: MKMapRect, metrics: RouteChevronMetrics, zoomScale: Double) {
        guard zoomScale > 0 else { return nil }
        let spacing = metrics.spacing / zoomScale
        guard spacing > 0, spacing.isFinite else { return nil }
        halfLength = metrics.halfLength / zoomScale
        halfWidth = metrics.halfWidth / zoomScale
        strokeWidth = metrics.strokeWidth / zoomScale
        let retrace = metrics.retraceClearance / zoomScale
        let crossing = metrics.overlapClearance / zoomScale
        let clearance = max(retrace, crossing)
        let reach = (halfLength + halfWidth) * 2
        centerBounds = mapRect.insetBy(dx: -reach, dy: -reach)

        // On repeated passes over the same ground, one mark can keep out
        // another which would have kept out a third, all the way across a
        // tile boundary. Look farther only if that chain reaches the ink.
        var margin = 0.0
        while margin.isFinite {
            let interior = centerBounds.insetBy(dx: -margin, dy: -margin)
            var pass = Pass(
                spacing: spacing,
                tile: centerBounds,
                interior: interior,
                search: interior.insetBy(dx: -clearance, dy: -clearance),
                field: RouteChevronField(retrace: retrace, crossing: crossing)
            )
            if pass.placeMarks(on: path) {
                marks = pass.placed
                return
            }
            margin = (margin + clearance) * 2
        }
        return nil
    }

    private struct Pass {
        let spacing: Double
        let tile: MKMapRect
        /// Marks in the interior have all their possible neighbors in `search`.
        let interior: MKMapRect
        let search: MKMapRect
        var field: RouteChevronField
        var placed: [RouteChevron] = []

        mutating func placeMarks(on path: Path) -> Bool {
            let points = path.line.points()
            for (block, distance) in path.blocks where search.intersects(block.bounds) {
                var next = spacing - distance.truncatingRemainder(dividingBy: spacing)
                for leg in block.legs where !path.pausedLegs.contains(leg) {
                    guard place(from: points[leg], to: points[leg + 1], next: &next) else { return false }
                }
            }
            return true
        }

        /// `next` is the distance to the next mark from the start of this leg,
        /// then from its end. Even the part out of sight counts toward it.
        private mutating func place(from a: MKMapPoint, to b: MKMapPoint, next: inout Double) -> Bool {
            let dx = b.x - a.x, dy = b.y - a.y
            let length = (dx * dx + dy * dy).squareRoot()
            guard length >= next, length > 0 else {
                next -= length
                return true
            }
            let first = next
            let steps = ((length - first) / spacing).rounded(.down) + 1
            next = first + steps * spacing - length

            // Project the search area onto the leg. Even a leg that crosses it
            // can have thousands of marks on either side at walking scale.
            let ux = dx / length, uy = dy / length
            let center = (search.midX - a.x) * ux + (search.midY - a.y) * uy
            let reach = (search.width * abs(ux) + search.height * abs(uy)) / 2
            var index = max(0, ((center - reach - first) / spacing).rounded(.up))
            let end = min(length, center + reach)
            while index < steps {
                // Both tiles compute a shared mark from the same origin.
                let distance = first + index * spacing
                guard distance <= end, index + 1 > index else { break }
                let point = MKMapPoint(x: a.x + ux * distance, y: a.y + uy * distance)
                if search.contains(point), !consider(point, ux: ux, uy: uy) { return false }
                index += 1
            }
            return true
        }

        private mutating func consider(_ point: MKMapPoint, ux: Double, uy: Double) -> Bool {
            let mark = RouteChevron(x: point.x, y: point.y, ux: ux, uy: uy)
            let claim = field.claim(mark, nearEdge: !interior.contains(point))
            guard tile.contains(point) else { return true }
            switch claim {
            case .unresolved: return false
            case .draw: placed.append(mark)
            case .drop: break
            }
            return true
        }
    }
}
