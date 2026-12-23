//
//  CommunityQueryPolicy.swift
//  OpenHikes
//
//  What a search of the map on screen asks about, and when the map is too far
//  out to ask about at all: there, "near here" means nothing and the rows would
//  be arbitrary ones.
//
//  Nothing here asks. Overpass allows a few requests per address, so a pan only
//  records where the map is, and ``CommunityBrowser`` asks when the hiker does.
//

import CoreLocation
import Foundation
import MapKit
import OpenHikesData

/// The area a nearby search asks about, and how many rows it asks for.
enum CommunityQueryPolicy {
    /// Smallest radius worth asking CloudKit about: under it the server's own
    /// resolution is coarser than the question. OpenStreetMap is asked about
    /// the rectangle on screen, however small. See
    /// ``CommunitySearchArea/visibleSpan``.
    static let minimumRadiusMeters: Double = 10_000
    /// Largest radius worth asking about, and the zoom ceiling with it.
    ///
    /// ``CuratedTrailQuery/maximumRadiusMeters`` itself: between two ceilings,
    /// a tap would search the published hikes alone and nothing would say why
    /// there are no trails.
    static let maximumRadiusMeters: Double = CuratedTrailQuery.maximumRadiusMeters
    /// How many rows a search asks for: more than fits on a phone, and few
    /// enough that one page of a query usually answers it.
    static let resultLimit = 25
    /// How many rows a wide search asks for. Still nearest first, and still
    /// short of the map's edges where trails are dense, by the owner's choice:
    /// on maps 200 km across, the fiftieth row stood 7 km from the middle
    /// around Stuttgart and 66 km around Bergen.
    static let wideResultLimit = 50

    /// How many rows a search of `area` asks for: ``wideResultLimit`` where it
    /// is wider than Overpass is asked about, and ``resultLimit`` everywhere
    /// else.
    ///
    /// Only past that line is the longer page affordable. The routes there come
    /// out of the squares with their lines, where an Overpass answer draws no
    /// more than ``CuratedTrailQuery/geometryBatchLimit``.
    static func resultLimit(for area: CommunitySearchArea) -> Int {
        CuratedTrailQuery.isWithinOverpassCeiling(area) ? resultLimit : wideResultLimit
    }

    /// The area a search of `region` asks about, or `nil` for a map zoomed out
    /// past ``maximumRadiusMeters``. `region` is the map above the sheet: see
    /// ``MapView/Coordinator/areaSearchRegion(of:sheet:)``.
    static func searchArea(for region: MKCoordinateRegion) -> CommunitySearchArea? {
        guard isWithinCeiling(region) else { return nil }
        return CommunitySearchArea(
            coordinate: region.center,
            radiusMeters: max(visibleRadiusMeters(for: region), minimumRadiusMeters),
            visibleSpan: CommunitySearchArea.Span(
                latitudeDelta: region.span.latitudeDelta,
                longitudeDelta: region.span.longitudeDelta
            )
        )
    }

    /// Whether `region` is zoomed in far enough to be asked about at all.
    ///
    /// Tests the *unclamped* radius, because a clamped one is never past the
    /// ceiling. "Within" rather than "past", so that a radius that is not a
    /// number is refused.
    ///
    /// The pill's tap asks this too, or it could hand the browser a region the
    /// browser refuses. See
    /// ``MapView/Coordinator/areaSearchRegionForTap(of:within:)``.
    static func isWithinCeiling(_ region: MKCoordinateRegion) -> Bool {
        visibleRadiusMeters(for: region) <= maximumRadiusMeters
    }

    /// Half the longer edge of the visible region, unclamped. The longer edge,
    /// so that the circle reaches every edge of the screen. It still falls
    /// short of the corners.
    static func visibleRadiusMeters(for region: MKCoordinateRegion) -> Double {
        let latitudeMeters = region.span.latitudeDelta * RouteGeometry.metersPerDegreeLatitude
        let longitudeMeters = region.span.longitudeDelta
            * RouteGeometry.metersPerDegreeLongitude(atLatitude: region.center.latitude)
        return max(latitudeMeters, abs(longitudeMeters)) / 2
    }
}

// MARK: - A typed name

extension CommunityQueryPolicy {
    /// How far from the middle of the map a typed name is looked for among
    /// OpenStreetMap's routes: as far as the map on screen reaches, within
    /// these bounds.
    ///
    /// The floor makes a name findable at a street's zoom: from the middle of
    /// Budapest, the first hills are twelve kilometers out.
    ///
    /// The ceiling is what a pause in the typing may cost, since each square is
    /// read off the device again at every pause: 12 to 20 squares at the floor
    /// and 35 to 48 at the ceiling, at 47°N. The largest square measured is 168
    /// KB and took 1.8 ms to read. A map zoomed out past it is looked in around
    /// its middle.
    static let titleSearchRadiusMeters: ClosedRange<Double> = 25_000...50_000

    /// The part of the map a typed name is looked for in, around the middle of
    /// `region`: see ``titleSearchRadiusMeters``. A circle with no
    /// ``CommunitySearchArea/visibleSpan``, because the sheet has just covered
    /// most of the map.
    static func titleSearchArea(for region: MKCoordinateRegion) -> CommunitySearchArea {
        let visible = visibleRadiusMeters(for: region)
        let radius = visible.isFinite
            ? min(max(visible, titleSearchRadiusMeters.lowerBound), titleSearchRadiusMeters.upperBound)
            : titleSearchRadiusMeters.lowerBound
        return CommunitySearchArea(coordinate: region.center, radiusMeters: radius)
    }
}
