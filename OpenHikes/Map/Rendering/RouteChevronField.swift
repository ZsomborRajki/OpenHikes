//
//  RouteChevronField.swift
//  OpenHikes
//
//  Which of a route's direction chevrons are drawn where it runs over ground it
//  has already covered. An out-and-back would stamp two opposed chevrons on
//  every stretch, at every zoom, because their spacing is in screen points.
//
//  So a chevron is claimed here before it is drawn, against the ones already
//  placed in the same pass, and dropped on ground an earlier one covers. Where
//  the headings differ, a route crossing itself, both are kept and only kept
//  from printing on top of each other.
//
//  In map points at the pass's own zoom scale, so two legs a few meters apart
//  are one stretch until the zoom tells them apart.
//

import CoreGraphics
import OpenHikesData

nonisolated struct RouteChevron: Equatable, Sendable {
    let x: Double
    let y: Double
    /// Unit vector along the direction of travel.
    let ux: Double
    let uy: Double
}

/// The chevrons already placed in one draw pass, bucketed on a grid so a
/// candidate is compared with its neighbors only.
nonisolated struct RouteChevronField {
    enum Claim {
        case draw
        case drop
        case unresolved
    }

    private struct Bucket {
        var drawn: [RouteChevron] = []
        /// Thousands of laps can put the same unresolved mark here. Only
        /// the possibility of a conflict matters until the search widens.
        var pending = CGRect.null
        var heading: RouteChevron?

        mutating func include(_ mark: RouteChevron) {
            if pending.isNull {
                heading = mark
            } else if let heading, heading.ux != mark.ux || heading.uy != mark.uy {
                self.heading = nil
            }
            pending = pending.union(CGRect(x: mark.x, y: mark.y, width: 0, height: 0))
        }
    }

    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    /// The clearance from an earlier chevron along the same ground, in either
    /// direction.
    private let retrace: Double
    /// The clearance when the headings differ, which only has to avoid overdraw.
    private let crossing: Double
    /// Side of one bucket: the wider clearance, so whatever a candidate conflicts
    /// with is in one of the nine cells around it.
    private let cell: Double
    private var buckets: [Cell: Bucket] = [:]

    init(retrace: Double, crossing: Double) {
        self.retrace = retrace
        self.crossing = crossing
        let widest = max(retrace, crossing)
        cell = widest.isFinite && widest > 0 ? widest : 1
    }

    /// An earlier mark just beyond the search area might block one near
    /// its edge. Carry that uncertainty through conflicts. Only a definite
    /// winner can eliminate a mark, and a dropped one claims nothing.
    mutating func claim(_ chevron: RouteChevron, nearEdge: Bool) -> Claim {
        let home = cellIndex(x: chevron.x, y: chevron.y)
        var unresolved = nearEdge
        for gx in (home.x - 1)...(home.x + 1) {
            for gy in (home.y - 1)...(home.y + 1) {
                guard let bucket = buckets[Cell(x: gx, y: gy)] else { continue }
                if bucket.drawn.contains(where: { conflicts(chevron, with: $0) }) { return .drop }
                if !unresolved, mayConflict(chevron, in: bucket) { unresolved = true }
            }
        }
        if unresolved {
            buckets[home, default: Bucket()].include(chevron)
            return .unresolved
        }
        buckets[home, default: Bucket()].drawn.append(chevron)
        return .draw
    }

    private func conflicts(_ chevron: RouteChevron, with other: RouteChevron) -> Bool {
        let dx = chevron.x - other.x, dy = chevron.y - other.y
        let clearance = clearance(between: chevron, and: other)
        return dx * dx + dy * dy < clearance * clearance
    }

    /// Distance to the nearest possible center in the bucket. An
    /// overestimate of the area can only ask for another pass. Preserve a
    /// shared heading so even the widest arrows on a straight leg can
    /// follow each other one spacing apart.
    private func mayConflict(_ mark: RouteChevron, in bucket: Bucket) -> Bool {
        let bounds = bucket.pending
        guard !bounds.isNull else { return false }
        let dx = max(0, bounds.minX - mark.x, mark.x - bounds.maxX)
        let dy = max(0, bounds.minY - mark.y, mark.y - bounds.maxY)
        let reach = bucket.heading.map { clearance(between: mark, and: $0) } ?? cell
        return dx * dx + dy * dy < reach * reach
    }

    private func clearance(between chevron: RouteChevron, and other: RouteChevron) -> Double {
        // Unsigned: a heading and its reverse both mean the same ground.
        let alignment = abs(chevron.ux * other.ux + chevron.uy * other.uy)
        return alignment >= RouteChevronMetrics.collinearAlignment ? retrace : crossing
    }

    private func cellIndex(x: Double, y: Double) -> Cell {
        Cell(x: Self.index(x / cell), y: Self.index(y / cell))
    }

    /// Clamped, because `Int(_:)` traps on a value past its range or a non-finite
    /// one, and a trap in a draw pass takes the app down.
    private static func index(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(max(-indexLimit, min(indexLimit, value.rounded(.down))))
    }

    /// Well inside `Int`'s range, and far outside the map's: the whole world
    /// is 2.7e8 map points across.
    private static let indexLimit: Double = 1e15
}
