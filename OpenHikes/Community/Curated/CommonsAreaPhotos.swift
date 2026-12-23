//
//  CommonsAreaPhotos.swift
//  OpenHikes
//
//  Which Wikimedia Commons photographs to show for an area of the map: the
//  trail maker's *Search this area*, and the *Community* tab's.
//
//  The map on screen is cut into cells, each cell offers the photograph nearest
//  its own middle, and only then do the rest fill in from the middle of the
//  area outwards. Without the grid, a valley's whole allowance went to the
//  village at the middle of the screen.
//
//  **The rectangle on screen, asked about as a circle.** A geosearch takes only
//  a circle, so it is the one through the rectangle's corners, no wider than
//  ``CommonsTrailPhotos/maximumRadiusMeters``. What comes back is kept inside
//  the rectangle and the grid is cut over it: over the circle's square, half
//  its cells stood off a tall map's sides. An area with no rectangle takes its
//  circle's square.
//
//  One photographer is held back as along a route. The pins stay where the
//  camera stood, because there is no line to snap them to.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

nonisolated enum CommonsAreaPhotos {
    /// How many photographs one search shows at most: a four-by-four grid's
    /// worth.
    static let photoLimit = 16

    /// `area` as one geosearch asks about it. The rectangle stays on it,
    /// because it is what the answer is kept inside.
    static func asked(_ area: CommunitySearchArea) -> CommunitySearchArea {
        var asked = area
        if let corner = corner(of: area) {
            asked.radiusMeters = (corner.east * corner.east + corner.north * corner.north).squareRoot()
        }
        guard asked.radiusMeters > CommonsTrailPhotos.maximumRadiusMeters else { return asked }
        asked.radiusMeters = CommonsTrailPhotos.maximumRadiusMeters
        return asked
    }

    /// At most `limit` of `candidates`, one a cell of a grid over `area` first
    /// and then those nearest its middle, returned nearest the middle first.
    /// Only what stands inside the area's rectangle and within its radius is
    /// kept.
    static func spread(
        _ candidates: [CommonsPhotoCandidate],
        in area: CommunitySearchArea,
        limit: Int
    ) -> [CommonsPhotoCandidate] {
        picker(limit: limit, in: area).spread(kept(candidates, in: area))
    }

    /// The `limit` photographs to show out of the files that turned out to be
    /// showable, with a photographer's pictures past the limit offered only to
    /// cells nothing else covers.
    static func chosen(
        _ candidates: [CommonsPhotoCandidate],
        authors: [Int: String],
        limit: Int,
        in area: CommunitySearchArea
    ) -> [CommonsPhotoCandidate] {
        picker(limit: limit, in: area).chosen(kept(candidates, in: area), authors: authors)
    }

    /// Each file once, where it stands inside the area's rectangle and within
    /// its radius.
    private static func kept(
        _ candidates: [CommonsPhotoCandidate],
        in area: CommunitySearchArea
    ) -> [CommonsPhotoCandidate] {
        let reach = reach(of: area)
        return candidates.uniqued(on: \.pageID).filter { candidate in
            let offset = offset(of: candidate, in: area)
            return offset.distance <= area.radiusMeters
                && abs(offset.east) <= reach.east
                && abs(offset.north) <= reach.north
        }
    }

    private static func picker(
        limit: Int,
        in area: CommunitySearchArea
    ) -> CommonsPhotoPicker<CommonsPhotoCandidate, Cell> {
        let side = side(for: limit)
        let nearer = { (lhs: CommonsPhotoCandidate, rhs: CommonsPhotoCandidate) in
            nearerTheMiddle(lhs, rhs, of: area)
        }
        return CommonsPhotoPicker(
            limit: limit,
            bucket: { cell(of: $0, in: area, side: side) },
            isBetter: nearer,
            isBetterInBucket: { nearerTheMiddle($0, $1, ofCell: $2, in: area, side: side) },
            isShownBefore: nearer
        )
    }

    // MARK: - The grid

    /// How many cells a side of the grid has: enough for every photograph
    /// wanted.
    private static func side(for limit: Int) -> Int {
        max(1, Int(Double(limit).squareRoot().rounded(.up)))
    }

    private struct Cell: Hashable {
        var column: Int
        var row: Int
    }

    /// Meters east and north of the area's middle, and the distance between.
    /// Flat, which is enough for a circle no more than twenty kilometers
    /// across, and measured the short way round the date line.
    private static func offset(
        of candidate: CommonsPhotoCandidate,
        in area: CommunitySearchArea
    ) -> (east: Double, north: Double, distance: Double) {
        let offset = RouteGeometry.localOffset(from: area.coordinate, to: candidate.coordinate)
        return (offset.x, offset.y, (offset.x * offset.x + offset.y * offset.y).squareRoot())
    }

    /// Meters east and north from the middle of `area` to the corner of its
    /// rectangle, or `nil` for an area that is only a circle.
    private static func corner(of area: CommunitySearchArea) -> (east: Double, north: Double)? {
        guard let span = area.visibleSpan else { return nil }
        let corner = RouteGeometry.localOffset(
            from: area.coordinate,
            to: CLLocationCoordinate2D(
                latitude: area.latitude + span.latitudeDelta / 2,
                longitude: area.longitude + span.longitudeDelta / 2
            )
        )
        return (corner.x, corner.y)
    }

    /// Meters east and north from the middle of `area` to the edges of what is
    /// kept and gridded: its rectangle, as far as its radius reaches, or the
    /// square around its circle.
    private static func reach(of area: CommunitySearchArea) -> (east: Double, north: Double) {
        let radius = area.radiusMeters
        guard let corner = corner(of: area) else { return (radius, radius) }
        return (min(corner.east, radius), min(corner.north, radius))
    }

    private static func cell(of candidate: CommonsPhotoCandidate, in area: CommunitySearchArea, side: Int) -> Cell {
        let offset = offset(of: candidate, in: area)
        let reach = reach(of: area)
        func index(_ meters: Double, within half: Double) -> Int {
            let width = 2 * max(half, 1) / Double(side)
            return min(max(Int(((meters + half) / width).rounded(.down)), 0), side - 1)
        }
        return Cell(column: index(offset.east, within: reach.east), row: index(offset.north, within: reach.north))
    }

    private static func nearerTheMiddle(
        _ lhs: CommonsPhotoCandidate,
        _ rhs: CommonsPhotoCandidate,
        of area: CommunitySearchArea
    ) -> Bool {
        let left = offset(of: lhs, in: area).distance
        let right = offset(of: rhs, in: area).distance
        return left == right ? lhs.pageID < rhs.pageID : left < right
    }

    private static func nearerTheMiddle(
        _ lhs: CommonsPhotoCandidate,
        _ rhs: CommonsPhotoCandidate,
        ofCell cell: Cell,
        in area: CommunitySearchArea,
        side: Int
    ) -> Bool {
        let reach = reach(of: area)
        let width = (east: 2 * max(reach.east, 1) / Double(side), north: 2 * max(reach.north, 1) / Double(side))
        let middle = (
            east: -reach.east + (Double(cell.column) + 0.5) * width.east,
            north: -reach.north + (Double(cell.row) + 0.5) * width.north
        )
        func distance(_ candidate: CommonsPhotoCandidate) -> Double {
            let offset = offset(of: candidate, in: area)
            let east = offset.east - middle.east
            let north = offset.north - middle.north
            return (east * east + north * north).squareRoot()
        }
        let left = distance(lhs)
        let right = distance(rhs)
        return left == right ? lhs.pageID < rhs.pageID : left < right
    }
}
