//
//  CuratedTrailQuery.swift
//  OpenHikes
//
//  What the app asks OpenStreetMap for when a hiker searches an area: one
//  Overpass request for the map most searches cover, two for a wide one.
//
//  **The lines come with the list only when the area is small.** Over one
//  Berchtesgaden box `out geom` returned 7.0 MB for 105 route relations, and
//  `out tags bb` 43.7 KB. So a wide area is asked for tags and bounding boxes,
//  and then for the lines of the page by id. But `overpass-api.de` held every
//  request it admitted for 25 to 52 seconds whatever it asked (2026-10-21), so
//  where the lines are small one request beats two: a median of 37 seconds to a
//  drawn list against 68. ``areaRequest(in:)`` decides.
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

    /// The widest search Overpass is asked about, in meters of radius. The
    /// listing pass grows with the box's area: 44 KB over a 17 × 28 km box in
    /// dense Alpine mapping, so about 350 KB at this ceiling and megabytes at
    /// ``maximumRadiusMeters``. Between the two only the squares are asked.
    static let maximumOverpassRadiusMeters: Double = 40_000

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

    /// The widest search, in square meters of box, whose lines are asked for
    /// with its list: the map above a half-height sheet, up to about seventeen
    /// kilometers across. The densest box measured, 141 km² of the Pilis hills,
    /// carried 55 day hikes in 2.9 MB of JSON, 0.4 MB gzipped.
    static let maximumOneRequestAreaSquareMeters: Double = 300_000_000

    /// How many routes one search keeps lines for, and the most a geometry pass
    /// names. That pass is about 420 KB for routes of median size and 1.4 MB
    /// for the largest twenty-five in one box.
    static let geometryBatchLimit = 25

    /// How long Overpass may spend on each pass, in seconds. A one-request
    /// search draws every line in its box, so it takes the geometry pass's
    /// figure. The client waits longer than either
    /// (``OverpassRequest/idleTimeout(forServerTimeout:)``), so that the server
    /// gives up first and says why.
    static let listingTimeoutSeconds = 25
    static let geometryTimeoutSeconds = 30

    /// A south/west/north/east box, in degrees, as Overpass spells one.
    struct BoundingBox: Codable, Hashable, Sendable {
        var south: Double
        var west: Double
        var north: Double
        var east: Double

        /// The four numbers in the order an Overpass filter takes them.
        var overpassLiteral: String {
            "\(south),\(west),\(north),\(east)"
        }
    }
}

// MARK: - Turning a search area into a box

nonisolated extension CuratedTrailQuery {
    /// Where `cos(latitude)` stops being a usable divisor. Beyond it a fixed
    /// distance spans the whole world's longitudes, and there is no box.
    private static let polarLatitudeLimit: Double = 89

    /// The box around `area`'s circle, or `nil` when the area is too wide to
    /// ask about. For an area that is only a circle; one with a rectangle takes
    /// ``visibleBox(for:)``.
    ///
    /// Longitude is continuous here, not wrapped: near the date line `west` can
    /// be below −180 or `east` above 180, which Overpass does not take.
    /// ``searchBoxes(for:)`` splits it, and is what callers use.
    static func circumscribingBox(for area: CommunitySearchArea) -> BoundingBox? {
        guard area.radiusMeters > 0, area.radiusMeters <= maximumRadiusMeters else {
            return nil
        }
        let latitude = area.latitude
        guard abs(latitude) < polarLatitudeLimit else { return nil }

        let latitudeSpan = area.radiusMeters / RouteGeometry.metersPerDegreeLatitude
        let longitudeSpan = area.radiusMeters
            / RouteGeometry.metersPerDegreeLongitude(atLatitude: latitude)
        guard latitudeSpan.isFinite, longitudeSpan.isFinite, area.longitude.isFinite else { return nil }

        // Before the span is applied, so that ``searchBoxes(for:)`` has one
        // seam to look for. A map can hand back a longitude that has wrapped
        // several times.
        let longitude = RouteGeometry.normalizedLongitude(area.longitude)
        return BoundingBox(
            south: max(-90, latitude - latitudeSpan),
            west: longitude - longitudeSpan,
            north: min(90, latitude + latitudeSpan),
            east: longitude + longitudeSpan
        )
    }

    /// The rectangle the hiker could see when they asked about `area`, or `nil`
    /// when it carries none or an unusable one. No floor on its size: the floor
    /// on the radius is CloudKit's (``CommunitySearchArea``), and Overpass
    /// answers a box exactly. Longitude is continuous, as in
    /// ``circumscribingBox(for:)``.
    static func visibleBox(for area: CommunitySearchArea) -> BoundingBox? {
        guard let span = area.visibleSpan,
              span.latitudeDelta > 0, span.longitudeDelta > 0,
              span.latitudeDelta.isFinite, span.longitudeDelta.isFinite,
              area.longitude.isFinite, abs(area.latitude) < polarLatitudeLimit,
              reachMeters(of: area) <= maximumRadiusMeters
        else { return nil }
        let longitude = RouteGeometry.normalizedLongitude(area.longitude)
        return BoundingBox(
            south: max(-90, area.latitude - span.latitudeDelta / 2),
            west: longitude - span.longitudeDelta / 2,
            north: min(90, area.latitude + span.latitudeDelta / 2),
            east: longitude + span.longitudeDelta / 2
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

    /// Whether Overpass may be asked about `area`. An area whose reach is not a
    /// number is refused.
    static func isWithinOverpassCeiling(_ area: CommunitySearchArea) -> Bool {
        reachMeters(of: area) <= maximumOverpassRadiusMeters
    }

    /// The boxes a search of `area` asks about: one, two where it crosses the
    /// antimeridian, or none where there is nothing to ask. Split rather than
    /// clamped, or the far side of the date line goes missing from the answer.
    /// Two boxes are still one request: see ``areaRequest(in:)``.
    static func searchBoxes(for area: CommunitySearchArea) -> [BoundingBox] {
        let asked = area.visibleSpan == nil ? circumscribingBox(for: area) : visibleBox(for: area)
        guard let box = asked else { return [] }
        if box.west < -180 {
            return [
                BoundingBox(south: box.south, west: box.west + 360, north: box.north, east: 180),
                BoundingBox(south: box.south, west: -180, north: box.north, east: box.east),
            ]
        }
        if box.east > 180 {
            return [
                BoundingBox(south: box.south, west: box.west, north: box.north, east: 180),
                BoundingBox(south: box.south, west: -180, north: box.north, east: box.east - 360),
            ]
        }
        return [box]
    }
}

// MARK: - The queries

nonisolated extension CuratedTrailQuery {
    /// What one area search sends.
    struct AreaRequest: Equatable, Sendable {
        let query: String
        let timeoutSeconds: Int
        /// Whether the answer carries every route's line, or is the listing a
        /// second request completes.
        let drawsLines: Bool
    }

    /// The request a search of `boxes` makes: with the lines up to
    /// ``maximumOneRequestAreaSquareMeters`` of box, the listing alone beyond
    /// it, and `nil` for no boxes.
    static func areaRequest(in boxes: [BoundingBox]) -> AreaRequest? {
        let area = boxes.reduce(0) { $0 + areaSquareMeters(of: $1) }
        guard area <= maximumOneRequestAreaSquareMeters else {
            return listingQuery(in: boxes).map { query in
                AreaRequest(query: query, timeoutSeconds: listingTimeoutSeconds, drawsLines: false)
            }
        }
        return listingWithLinesQuery(in: boxes).map { query in
            AreaRequest(query: query, timeoutSeconds: geometryTimeoutSeconds, drawsLines: true)
        }
    }

    /// How much ground a search box covers, in square meters, on flat ground.
    /// For a box ``searchBoxes(for:)`` has split, whose `east` is never west of
    /// its `west`.
    static func areaSquareMeters(of box: BoundingBox) -> Double {
        let middle = (box.south + box.north) / 2
        let height = (box.north - box.south) * RouteGeometry.metersPerDegreeLatitude
        let width = (box.east - box.west) * RouteGeometry.metersPerDegreeLongitude(atLatitude: middle)
        return height * width
    }

    /// Every named hiking route that touches `boxes`, tags and bounding box
    /// only. `bb` and not `center`: the box decides whether a route is a day
    /// hike. A union, so that two boxes are one request.
    static func listingQuery(in boxes: [BoundingBox]) -> String? {
        guard !boxes.isEmpty else { return nil }
        return """
        [out:json][timeout:\(listingTimeoutSeconds)];
        (
        \(boxes.map(routeFilter(in:)).joined(separator: "\n"))
        );
        out tags bb;
        """
    }

    /// The same routes as ``listingQuery(in:)``, each with its line. By box
    /// rather than by id, so only for the small boxes ``areaRequest(in:)``
    /// gives it.
    static func listingWithLinesQuery(in boxes: [BoundingBox]) -> String? {
        guard !boxes.isEmpty else { return nil }
        return """
        [out:json][timeout:\(geometryTimeoutSeconds)];
        (
        \(boxes.map(routeFilter(in:)).joined(separator: "\n"))
        );
        out geom;
        """
    }

    /// The one filter both shapes of search use. Testing the member count here
    /// takes the continental paths out before Overpass measures a box from
    /// every member, which was half the listing pass's time. 103 of 106
    /// measured relations have a name.
    private static func routeFilter(in box: BoundingBox) -> String {
        "  rel[\"route\"=\"hiking\"][\"name\"](\(box.overpassLiteral))"
            + "(if: count_members() < \(maximumMemberCount));"
    }

    /// The member geometry of the relations `ids` names, at most
    /// ``geometryBatchLimit`` of them, or `nil` for none. `out geom` puts the
    /// coordinates inline on each member way, so node ids need no request of
    /// their own.
    static func geometryQuery(ids: [Int64]) -> String? {
        guard !ids.isEmpty else { return nil }
        let list = ids.prefix(geometryBatchLimit)
            .map(String.init)
            .joined(separator: ",")
        return """
        [out:json][timeout:\(geometryTimeoutSeconds)];
        rel(id:\(list));
        out geom;
        """
    }
}

// MARK: - Which routes are day hikes

nonisolated extension CuratedTrailQuery {
    /// How wide `box` is, in degrees of longitude, read the short way round.
    ///
    /// Overpass's `bb` is a plain minimum and maximum, so a route across the
    /// date line comes back as `minlon −179.99, maxlon 179.99`. A width over
    /// 180° can only be that: no day hike spans half the planet.
    /// ``spanMeters(of:)`` and ``center(of:)`` both go through this.
    static func longitudeSpanDegrees(of box: BoundingBox) -> Double {
        // Overpass emits `minlon <= maxlon`, so there is one direction to fix.
        let raw = box.east - box.west
        return raw > 180 ? raw - 360 : raw
    }

    /// The diagonal of `box` on the ground, in meters. Great-circle along each
    /// edge: a degree of longitude is 111 km at the equator and 56 km at 60°N.
    static func spanMeters(of box: BoundingBox) -> Double {
        let height = RouteGeometry.distanceMeters(
            from: CLLocationCoordinate2D(latitude: box.south, longitude: box.west),
            to: CLLocationCoordinate2D(latitude: box.north, longitude: box.west)
        )
        let width = RouteGeometry.distanceMeters(
            from: CLLocationCoordinate2D(latitude: box.south, longitude: box.west),
            to: CLLocationCoordinate2D(
                latitude: box.south,
                longitude: box.west + longitudeSpanDegrees(of: box)
            )
        )
        return (height * height + width * width).squareRoot()
    }

    /// Whether a route with this bounding box is a day hike. See this file's
    /// header.
    static func isDayHike(box: BoundingBox) -> Bool {
        let span = spanMeters(of: box)
        return span.isFinite && span <= maximumSpanMeters
    }

    /// The center of `box`: where a curated route's pin stands, and what it is
    /// sorted and found by.
    ///
    /// Not the first point of the line, as for a published hike: member ways
    /// come in any order, so a relation's first point is no trailhead. And not
    /// the average of `west` and `east`, which puts a route across the date
    /// line on the far side of the world.
    static func center(of box: BoundingBox) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: (box.south + box.north) / 2,
            longitude: RouteGeometry.normalizedLongitude(box.west + longitudeSpanDegrees(of: box) / 2)
        )
    }
}
