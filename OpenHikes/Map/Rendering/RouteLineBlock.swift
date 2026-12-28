//
//  RouteLineBlock.swift
//  OpenHikes
//
//  A cheap way to reject a stretch of a long line before projecting it for a
//  tap or placing its chevrons. Split the legs, so neighbors share a vertex
//  and even a leg that crosses the whole screen belongs to one block.
//

import MapKit

nonisolated struct RouteLineBlock {
    let legs: Range<Int>
    let bounds: MKMapRect

    private static let legsPerBlock = 64

    static func blocks(in line: MKPolyline) -> [Self] {
        var blocks: [Self] = []
        forEach(in: line) { blocks.append($0) }
        return blocks
    }

    static func forEach(in line: MKPolyline, _ visit: (Self) -> Void) {
        let last = line.pointCount - 1
        guard last >= 0 else { return }
        guard last > legsPerBlock else {
            visit(Self(legs: 0..<last, bounds: line.boundingMapRect))
            return
        }

        let points = line.points()
        for start in stride(from: 0, to: last, by: legsPerBlock) {
            let end = min(start + legsPerBlock, last)
            var low = points[start], high = low
            for index in (start + 1)...end {
                let point = points[index]
                low.x = min(low.x, point.x)
                low.y = min(low.y, point.y)
                high.x = max(high.x, point.x)
                high.y = max(high.y, point.y)
            }
            let rect = MKMapRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
            visit(Self(legs: start..<end, bounds: rect))
        }
    }
}
