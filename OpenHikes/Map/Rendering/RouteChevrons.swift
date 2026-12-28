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
    private let spacing: Double
    private let visible: MKMapRect
    private(set) var marks: [RouteChevron] = []

    init?(on path: Path, in mapRect: MKMapRect, metrics: RouteChevronMetrics, zoomScale: Double) {
        guard zoomScale > 0 else { return nil }
        spacing = metrics.spacing / zoomScale
        guard spacing > 0, spacing.isFinite else { return nil }
        halfLength = metrics.halfLength / zoomScale
        halfWidth = metrics.halfWidth / zoomScale
        strokeWidth = metrics.strokeWidth / zoomScale
        let retrace = metrics.retraceClearance / zoomScale
        let crossing = metrics.overlapClearance / zoomScale
        // Include both marks that reach over the edge and earlier marks that
        // can keep those out on a retraced stretch.
        let pad = (halfLength + halfWidth) * 2 + max(retrace, crossing)
        visible = mapRect.insetBy(dx: -pad, dy: -pad)

        var field = RouteChevronField(retrace: retrace, crossing: crossing)
        let points = path.line.points()
        for (block, distance) in path.blocks where visible.intersects(block.bounds) {
            var next = spacing - distance.truncatingRemainder(dividingBy: spacing)
            for leg in block.legs where !path.pausedLegs.contains(leg) {
                place(from: points[leg], to: points[leg + 1], next: &next, field: &field)
            }
        }
    }

    /// `next` is the distance to the next mark from the start of this leg,
    /// then from its end. Even the part out of sight counts toward it.
    private mutating func place(
        from a: MKMapPoint,
        to b: MKMapPoint,
        next: inout Double,
        field: inout RouteChevronField
    ) {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length >= next, length > 0 else {
            next -= length
            return
        }
        let first = next
        let steps = ((length - first) / spacing).rounded(.down) + 1
        next = first + steps * spacing - length

        // Project the padded tile onto the leg. Even a leg that crosses it
        // can have thousands of marks on either side at walking scale.
        let ux = dx / length, uy = dy / length
        let center = (visible.midX - a.x) * ux + (visible.midY - a.y) * uy
        let reach = (visible.width * abs(ux) + visible.height * abs(uy)) / 2
        let skipped = max(0, ((center - reach - first) / spacing).rounded(.up))
        var distance = first + skipped * spacing
        let end = min(length, center + reach)
        while distance <= end {
            let mark = RouteChevron(x: a.x + ux * distance, y: a.y + uy * distance, ux: ux, uy: uy)
            if visible.contains(MKMapPoint(x: mark.x, y: mark.y)), field.claim(mark) {
                marks.append(mark)
            }
            distance += spacing
        }
    }
}
