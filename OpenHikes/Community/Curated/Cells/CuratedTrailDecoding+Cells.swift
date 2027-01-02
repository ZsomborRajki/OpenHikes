//
//  CuratedTrailDecoding+Cells.swift
//  OpenHikes
//
//  Turning pre-built squares into the rows and lines an Overpass answer
//  becomes.
//
//  A ``TrailCellFile`` is put into the shape an `out geom` answer decodes to
//  and handed to the same rules, ``CuratedTrailDecoding/offered(_:)``.
//  `CuratedTrailSourceTests+Cells` holds the two to one answer.
//
//  What is decided here is which routes are in the area: those with a way that
//  has a point inside it, or that passes through it between two points outside,
//  as a forest road can on a zoomed-in map.
//
//  **Measured first, drawn only for the page.** Drawing a route is the
//  expensive half: a map two hundred kilometers across over Zürich had 15,306
//  routes, and drawing them all to keep fifty took 2.6 seconds of a Debug
//  build.
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated extension CuratedTrailDecoding {
    /// A route of a square that is in a search's area: measured, and not yet
    /// drawn.
    struct CellCandidate {
        let relation: TrailCellFile.Relation
        /// How many of the square's coordinate units make one degree.
        let scale: Double
        /// The extent of the relation's ways, in place of the box Overpass
        /// answers with.
        let bounds: Bounds
        /// How far the route's pin stands from the point the search is sorted
        /// outward from, in meters.
        let distanceMeters: Double
    }

    /// The relations in `cell` that have a way in one of `boxes`, each measured
    /// from `center` and none of them drawn. `boxes` are
    /// ``CuratedTrailQuery/searchBoxes(for:)``'s.
    static func candidates(
        in cell: TrailCellFile,
        touching boxes: [GridBox],
        from center: CLLocationCoordinate2D
    ) -> [CellCandidate] {
        let scale = Double(cell.coordinateScale)
        let areas = boxes.map { CellArea($0, scale: scale) }
        return cell.relations.compactMap { relation in
            // A relation with no point has no extent, and is in no area.
            guard areas.contains(where: { $0.holds(relation) }),
                  let bounds = relation.bounds(scale: scale)
            else { return nil }
            return CellCandidate(
                relation: relation,
                scale: scale,
                bounds: bounds,
                distanceMeters: RouteGeometry.distanceMeters(
                    from: center,
                    to: bounds.box.centerCoordinate
                )
            )
        }
    }

    /// The day hikes among `candidates` that stand nearest, each with its line,
    /// nearest first and no more than `limit` of them.
    static func trails(nearestOf candidates: [CellCandidate], limit: Int) -> [CuratedTrail] {
        drawn(candidates.sorted { $0.distanceMeters < $1.distanceMeters }, limit: limit)
    }

    /// The first `limit` of `candidates` that are day hikes with a line to
    /// draw, in the order they come, each relation once. Nothing past the one
    /// that fills the page is asked for; a sequence, so that a suite can count
    /// that.
    ///
    /// A relation is passed over only once a copy of it has drawn: two squares
    /// read from two builds can each hold a revision of it, of which perhaps
    /// only one draws.
    static func drawn(_ candidates: some Sequence<CellCandidate>, limit: Int) -> [CuratedTrail] {
        var page: [CuratedTrail] = []
        guard limit > 0 else { return page }
        var onPage: Set<Int64> = []
        for candidate in candidates where !onPage.contains(candidate.relation.id) {
            guard let trail = offered(Element(candidate)) else { continue }
            onPage.insert(trail.relationID)
            page.append(trail)
            if page.count == limit { break }
        }
        return page
    }

    /// The relation `relationID` of `cell` with its line, or `nil` when the
    /// square has none to draw.
    static func trail(_ relationID: Int64, in cell: TrailCellFile) -> CuratedTrail? {
        let scale = Double(cell.coordinateScale)
        guard let relation = cell.relations.first(where: { $0.id == relationID }),
              let bounds = relation.bounds(scale: scale)
        else { return nil }
        return drawn(Element(CellCandidate(relation: relation, scale: scale, bounds: bounds, distanceMeters: 0)))
    }
}

// MARK: - A relation, as Overpass would have answered it

nonisolated extension CuratedTrailDecoding.Element {
    /// `candidate`'s relation in the shape an `out geom` answer decodes to.
    init(_ candidate: CuratedTrailDecoding.CellCandidate) {
        type = "relation"
        id = candidate.relation.id
        tags = candidate.relation.tags
        members = candidate.relation.ways.map { CuratedTrailDecoding.Member($0, scale: candidate.scale) }
        bounds = candidate.bounds
    }
}

nonisolated extension CuratedTrailDecoding.Member {
    init(_ way: TrailCellFile.Way, scale: Double) {
        type = "way"
        role = way.role
        geometry = way.points.map { point in
            CuratedTrailDecoding.GeometryPoint(
                lat: Double(point.latitude) / scale,
                lon: Double(point.longitude) / scale
            )
        }
    }
}

nonisolated private extension TrailCellFile.Relation {
    /// The extent of the ways' points, in degrees, or `nil` for a relation with
    /// no point. Found in the square's own whole numbers and divided once, so
    /// that the box and the line cannot disagree by a rounding.
    func bounds(scale: Double) -> CuratedTrailDecoding.Bounds? {
        var extent: CellExtent?
        for way in ways {
            for point in way.points {
                extent = extent?.reaching(point) ?? CellExtent(southWest: point, northEast: point)
            }
        }
        return extent.map { extent in
            CuratedTrailDecoding.Bounds(
                minlat: Double(extent.southWest.latitude) / scale,
                minlon: Double(extent.southWest.longitude) / scale,
                maxlat: Double(extent.northEast.latitude) / scale,
                maxlon: Double(extent.northEast.longitude) / scale
            )
        }
    }
}

/// The corners of the box around some of a square's points, in its own units.
nonisolated private struct CellExtent {
    var southWest: TrailCellFile.Point
    var northEast: TrailCellFile.Point

    /// This box, grown to hold `point`.
    func reaching(_ point: TrailCellFile.Point) -> Self {
        Self(
            southWest: TrailCellFile.Point(
                latitude: min(southWest.latitude, point.latitude),
                longitude: min(southWest.longitude, point.longitude)
            ),
            northEast: TrailCellFile.Point(
                latitude: max(northEast.latitude, point.latitude),
                longitude: max(northEast.longitude, point.longitude)
            )
        )
    }
}

// MARK: - Which routes are in the area

/// One search box, in a square's own coordinate units.
nonisolated private struct CellArea {
    let bounds: GridBox
    /// Half the way round the world, in units: a longer step between two points
    /// has crossed the date line.
    let halfTurn: Double

    private static let halfTurnDegrees: Double = 180

    init(_ box: GridBox, scale: Double) {
        bounds = GridBox(
            south: box.south * scale,
            west: box.west * scale,
            north: box.north * scale,
            east: box.east * scale
        )
        halfTurn = Self.halfTurnDegrees * scale
    }

    /// Whether one of `relation`'s ways, in any role, has a point in this box
    /// or passes through it.
    func holds(_ relation: TrailCellFile.Relation) -> Bool {
        relation.ways.contains { way in
            guard var previous = way.points.first else { return false }
            if contains(previous) { return true }
            for point in way.points.dropFirst() {
                if contains(point) || crosses(from: previous, to: point) { return true }
                previous = point
            }
            return false
        }
    }

    private func contains(_ point: TrailCellFile.Point) -> Bool {
        let latitude = Double(point.latitude)
        let longitude = Double(point.longitude)
        return latitude >= bounds.south && latitude <= bounds.north
            && longitude >= bounds.west && longitude <= bounds.east
    }

    /// Whether the straight step between two points outside the box passes
    /// through it. A step across the date line does not count.
    private func crosses(from start: TrailCellFile.Point, to end: TrailCellFile.Point) -> Bool {
        let startLatitude = Double(start.latitude)
        let startLongitude = Double(start.longitude)
        let longitudeStep = Double(end.longitude) - startLongitude
        guard abs(longitudeStep) < halfTurn else { return false }
        return bounds.touches(
            from: (x: startLongitude, y: startLatitude),
            step: (x: longitudeStep, y: Double(end.latitude) - startLatitude)
        )
    }
}
