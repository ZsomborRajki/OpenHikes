//
//  CuratedTrailQuery.swift
//  OpenHikes
//
//  When the squares cannot answer a small search, Overpass returns the
//  routes with their lines. One request took a median of 37 seconds and two
//  took 68, because the server held each for 25 to 52 seconds regardless of
//  how much it was asked for.
//
//  **The bounding box is the day-hike filter.** `route=hiking` relations
//  include paths of 57 to 531 km, and only 2% state a `distance`. The box comes
//  free with the listing: a diagonal of at most ``maximumSpanMeters`` keeps 97
//  of 102 measured routes, 0.1 to 30.7 km long, and rejects exactly the five
//  continental ones. It is a proxy, and a generous one: a switchbacked 30 km
//  climb is kept.
//

import CoreLocation
import Foundation
import OpenHikesData

/// The Overpass requests a curated search makes, and which routes are worth
/// asking about. Apart from the fetcher, so that both can be tested without a
/// network.
nonisolated enum CuratedTrailQuery {
    /// The widest search there is, in meters of radius: the app's zoom ceiling,
    /// which ``CommunityQueryPolicy/maximumRadiusMeters`` is spelled as. The
    /// pre-built squares set it; ``TrailCellLibrary/maximumCellsPerSearch`` is
    /// what a search this wide reads.
    ///
    /// A wider area answers `[]` here. The policy refuses one before it is
    /// asked.
    static let maximumRadiusMeters: Double = 100_000

    /// The longest bounding-box diagonal a curated route may have, in meters.
    /// The longest kept route's box is 18.9 km across and the shortest rejected
    /// one's 55.9 km.
    ///
    /// Spelled in ``TrailCellGrid``, because the squares are filed by it:
    /// raised here alone, it would offer nothing more.
    static let maximumSpanMeters: Double = TrailCellGrid.maximumRouteSpanMeters

    /// The most members a relation may have and still be asked about: 209 for
    /// the largest of 832 measured day hikes, 609 for the smallest continental
    /// path. Spelled in ``TrailCellGrid`` for the reason ``maximumSpanMeters``
    /// is.
    static let maximumMemberCount = TrailCellGrid.maximumMemberCount

    /// A square about seventeen kilometers across. The densest box measured,
    /// 141 km² of the Pilis hills, carried 55 day hikes in 2.9 MB of JSON,
    /// 0.4 MB gzipped.
    static let maximumOverpassAreaSquareMeters: Double = 300_000_000

    /// The client waits longer so the server can say why it gave up
    /// (``OverpassRequest/idleTimeout(forServerTimeout:)``).
    static let geometryTimeoutSeconds = 30
}

// MARK: - Turning a search area into a box

nonisolated extension CuratedTrailQuery {
    /// Where `cos(latitude)` stops being a usable divisor. Beyond it a fixed
    /// distance spans the whole world's longitudes, and there is no box.
    private static let polarLatitudeLimit: Double = 89

    /// The box a search of `area` asks about: the rectangle of map it carries,
    /// or the square around its circle when it carries none. `nil` when there
    /// is nothing to ask about or the area is too wide.
    ///
    /// No floor on the rectangle's size: the floor on the radius is CloudKit's
    /// (``CommunitySearchArea``), and Overpass answers a box exactly.
    ///
    /// Longitude is continuous here, not wrapped: near the date line `west` can
    /// be below −180 or `east` above 180, which Overpass does not take.
    /// ``searchBoxes(for:)`` splits it, and is what callers use.
    static func box(for area: CommunitySearchArea) -> TrailCellBounds? {
        guard abs(area.latitude) < polarLatitudeLimit, area.longitude.isFinite,
              reachMeters(of: area) <= maximumRadiusMeters
        else { return nil }
        let halfHeight: Double
        let halfWidth: Double
        if let span = area.visibleSpan {
            halfHeight = span.latitudeDelta / 2
            halfWidth = span.longitudeDelta / 2
        } else {
            halfHeight = area.radiusMeters / RouteGeometry.metersPerDegreeLatitude
            halfWidth = area.radiusMeters / RouteGeometry.metersPerDegreeLongitude(atLatitude: area.latitude)
        }
        // Refuses what is not a number too. An infinite half is out of reach
        // already.
        guard halfHeight > 0, halfWidth > 0 else { return nil }

        // Before the width is applied, so that ``searchBoxes(for:)`` has one
        // seam to look for. A map can hand back a longitude that has wrapped
        // several times.
        let longitude = RouteGeometry.normalizedLongitude(area.longitude)
        return TrailCellBounds(
            south: max(-90, area.latitude - halfHeight),
            west: longitude - halfWidth,
            north: min(90, area.latitude + halfHeight),
            east: longitude + halfWidth
        )
    }

    /// How far a search of `area` reaches from its center, in meters: half the
    /// longer edge of its rectangle, or its radius when it carries none.
    /// Measured as ``CommunityQueryPolicy/visibleRadiusMeters(for:)`` measures
    /// the region, so the two agree about which are too wide.
    static func reachMeters(of area: CommunitySearchArea) -> Double {
        guard let span = area.visibleSpan else { return area.radiusMeters }
        let halfHeight = span.latitudeDelta / 2 * RouteGeometry.metersPerDegreeLatitude
        let halfWidth = span.longitudeDelta / 2 * RouteGeometry.metersPerDegreeLongitude(atLatitude: area.latitude)
        return max(halfHeight, halfWidth)
    }

    /// The boxes a search of `area` asks about: one, two where it crosses the
    /// antimeridian, or none where there is nothing to ask. Split rather than
    /// clamped, or the far side of the date line goes missing from the answer.
    /// Two boxes are still one request: see ``listingWithLinesQuery(in:)``.
    static func searchBoxes(for area: CommunitySearchArea) -> [TrailCellBounds] {
        guard let box = box(for: area) else { return [] }
        if box.west < -180 {
            return [
                TrailCellBounds(south: box.south, west: box.west + 360, north: box.north, east: 180),
                TrailCellBounds(south: box.south, west: -180, north: box.north, east: box.east),
            ]
        }
        if box.east > 180 {
            return [
                TrailCellBounds(south: box.south, west: box.west, north: box.north, east: 180),
                TrailCellBounds(south: box.south, west: -180, north: box.north, east: box.east - 360),
            ]
        }
        return [box]
    }
}

// MARK: - The queries

nonisolated extension CuratedTrailQuery {
    /// Both sides of a search crossing the date line count toward the ceiling.
    static func isWithinOverpassCeiling(_ boxes: [TrailCellBounds]) -> Bool {
        !boxes.isEmpty && boxes.reduce(0) { $0 + areaSquareMeters(of: $1) } <= maximumOverpassAreaSquareMeters
    }

    /// How much ground a search box covers, in square meters, on flat ground.
    /// For a box ``searchBoxes(for:)`` has split, whose `east` is never west of
    /// its `west`.
    static func areaSquareMeters(of box: TrailCellBounds) -> Double {
        let middle = (box.south + box.north) / 2
        let height = (box.north - box.south) * RouteGeometry.metersPerDegreeLatitude
        let width = (box.east - box.west) * RouteGeometry.metersPerDegreeLongitude(atLatitude: middle)
        return height * width
    }

    /// Every named hiking route that touches the search area, with its line.
    static func listingWithLinesQuery(in boxes: [TrailCellBounds]) -> String? {
        guard isWithinOverpassCeiling(boxes) else { return nil }
        return """
        [out:json][timeout:\(geometryTimeoutSeconds)];
        (
        \(boxes.map(routeFilter(in:)).joined(separator: "\n"))
        );
        out geom;
        """
    }

    /// Testing the member count leaves out continental paths before Overpass
    /// gathers their geometry. 103 of 106 measured relations have a name.
    private static func routeFilter(in box: TrailCellBounds) -> String {
        "  rel[\"route\"=\"hiking\"][\"name\"](\(box.overpassLiteral))"
            + "(if: count_members() < \(maximumMemberCount));"
    }

    /// For opening a route after it has left memory.
    static func geometryQuery(id: Int64) -> String {
        """
        [out:json][timeout:\(geometryTimeoutSeconds)];
        rel(id:\(id));
        out geom;
        """
    }
}

// MARK: - A box, as the app reads it

/// What of a box needs the app. The tool that files the squares compiles
/// ``TrailCellBounds`` without this file.
nonisolated extension TrailCellBounds {
    /// The four numbers in the order an Overpass filter takes them.
    var overpassLiteral: String {
        "\(south),\(west),\(north),\(east)"
    }

    /// Whether a route with this bounding box is a day hike. See this file's
    /// header.
    var isDayHike: Bool {
        let span = spanMeters
        return span.isFinite && span <= CuratedTrailQuery.maximumSpanMeters
    }

    /// Where a curated route's pin stands, and what it is sorted and found by:
    /// ``center``, with its longitude brought back into range.
    ///
    /// Not the first point of the line, as for a published hike: member ways
    /// come in any order, so a relation's first point is no trailhead.
    var centerCoordinate: CLLocationCoordinate2D {
        let center = center
        return CLLocationCoordinate2D(
            latitude: center.latitude,
            longitude: RouteGeometry.normalizedLongitude(center.longitude)
        )
    }
}
