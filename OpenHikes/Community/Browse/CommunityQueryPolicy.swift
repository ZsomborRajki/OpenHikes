//
//  CommunityQueryPolicy.swift
//  OpenHikes
//
//  What a search of the map on screen asks about, and when it is too far out
//  to ask at all: zoomed out past the ceiling, "near here" means nothing, and
//  the rows that came back would be arbitrary ones.
//
//  Nothing here asks. A settle only learns whether the map can be asked about,
//  and ``CommunityBrowser`` asks when the hiker does.
//
//  ## One ceiling, and it is OpenStreetMap's
//
//  There used to be two, 150 km here and 40 km in ``CuratedTrailQuery``, and
//  the band between them was written down as intended rather than as a gap.
//  It was a gap. Inside it the pill was enabled, a tap spent a CloudKit query,
//  and the curated half answered `[]` with no failure to report — so a hiker
//  looking at 100 km of map tapped *Search this area*, got no trails, and had
//  nothing on screen telling them that zooming in was the answer. Two ceilings
//  also meant two sentences to keep true about one control.
//
//  So this one *is* ``CuratedTrailQuery/maximumRadiusMeters`` rather than
//  merely being checked against it. It was 40 km while Overpass answered
//  every search, and is 100 km now that the pre-built squares do: the
//  ceiling follows whatever the OpenStreetMap half can be asked, and that
//  file says what a search that wide costs.
//
//  ## A wide search asks for a longer page
//
//  The list is the rows nearest the middle of the map, and how far out a
//  page of them reaches depends on how many trails the ground holds. So a
//  search wider than the old ceiling asks for twice the page —
//  ``resultLimit(for:)``. It is still nearest first, and still short of the
//  edges where trails are dense: the owner's choice between that, spreading
//  the rows over the map, and leaving the page as it was. Measured on
//  2026-11-14, on maps two hundred kilometres across, the fiftieth row stood
//  7 km from the middle around Stuttgart, 11 km around Dresden, 24 km around
//  Kraków and 66 km around Bergen.
//

import CoreLocation
import Foundation
import MapKit
import OpenHikesData

/// The area a nearby search asks about, and how many rows it asks for.
enum CommunityQueryPolicy {
    /// Smallest radius worth asking CloudKit about. Under this the server's
    /// own resolution is coarser than the question, so a smaller number would
    /// narrow the wording and not the answer.
    ///
    /// CloudKit's floor and nobody else's. OpenStreetMap is asked about the
    /// rectangle the hiker could see, however small, and Overpass answers a
    /// box exactly — see ``CommunitySearchArea/visibleSpan``. It used to
    /// inherit this one as a twenty-kilometre square, which at a valley's zoom
    /// was seventeen times the map above the sheet.
    static let minimumRadiusMeters: Double = 10_000
    /// Largest radius worth asking about, and the zoom ceiling with it: past
    /// this a result means "somewhere on this continent".
    ///
    /// **``CuratedTrailQuery/maximumRadiusMeters`` itself, not a number of its
    /// own.** See *One ceiling, and it is OpenStreetMap's* above. Spelled as a
    /// reference rather than copied so the two cannot drift back apart, which
    /// is how the band between them appeared in the first place.
    static let maximumRadiusMeters: Double = CuratedTrailQuery.maximumRadiusMeters
    /// How many rows a search asks for: more than fits on a phone, few enough
    /// that a list nobody scrolls to the bottom of does not pay for a second
    /// page — see ``CloudKitCommunityTransport``'s `run`, which deliberately
    /// drops the cursor.
    static let resultLimit = 25
    /// How many rows a wide search asks for. See *A wide search asks for a
    /// longer page* above.
    static let wideResultLimit = 50

    /// How many rows a search of `area` asks for: ``wideResultLimit`` where
    /// it is wider than Overpass is asked about, and ``resultLimit``
    /// everywhere else.
    ///
    /// The line is Overpass's ceiling and not a second figure, because the
    /// longer page is only affordable past it. There the OpenStreetMap rows
    /// come out of the squares with their lines, where an Overpass answer
    /// draws one geometry pass's worth and no more — see
    /// ``CuratedTrailQuery/geometryBatchLimit``. The page is the whole
    /// answer's: published hikes take their places in it first, as they do
    /// in the shorter one.
    static func resultLimit(for area: CommunitySearchArea) -> Int {
        CuratedTrailQuery.isWithinOverpassCeiling(area) ? resultLimit : wideResultLimit
    }

    /// The area a search of `region` asks about, or `nil` for a map zoomed out
    /// past ``maximumRadiusMeters``.
    ///
    /// `region` is the map above the sheet, not the whole view: see
    /// ``MapView/Coordinator/areaSearchRegion(of:sheet:)``. The area carries
    /// both shapes of the one question, the floored circle CloudKit is asked
    /// about and the rectangle OpenStreetMap is — see ``CommunitySearchArea``.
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
    /// The *unclamped* radius is what the ceiling is tested against, and the
    /// distinction is load-bearing: clamping first would make every region
    /// look like it was exactly at the ceiling and this could never refuse
    /// one. Written as "within" rather than "past" so a region whose radius is
    /// not a number is refused rather than searched.
    ///
    /// Shared with the pill's tap, not only ``searchArea(for:)``. A region the tap
    /// hands the browser has to be one this accepts, or the browser settles on
    /// a map it refuses, dims the pill it came from and asks nothing — see
    /// ``MapView/Coordinator/areaSearchRegionForTap(of:within:)``.
    static func isWithinCeiling(_ region: MKCoordinateRegion) -> Bool {
        visibleRadiusMeters(for: region) <= maximumRadiusMeters
    }

    /// Half the longer edge of the visible region, unclamped.
    ///
    /// The longer edge rather than the shorter so the circle reaches every
    /// edge of the screen: a hiker can see a trailhead at the edge of the
    /// map, and a radius that excluded it would be showing a hike and
    /// refusing to list it. It still falls short of the corners, which only
    /// half the diagonal reaches. That is the circle Commons is asked about,
    /// because its answer is kept to the screen — see ``CommonsAreaPhotos``.
    ///
    /// Returned raw so ``isWithinCeiling(_:)`` can tell "zoomed out past the
    /// ceiling" from "at the ceiling", which are different answers.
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
    /// OpenStreetMap's routes: as far as the map on screen reaches, and never
    /// less than the lower bound nor more than the upper.
    ///
    /// **The floor** is what makes a name findable at the zoom a hiker reads a
    /// city at. Over Budapest at a street's zoom, *Sisakvirág tanösvény* —
    /// the trail this was asked for by — starts twelve kilometres out, on the
    /// first hills; twenty-five takes in the hills round a city, the way the
    /// place suggestions above it reach past the map.
    ///
    /// **The ceiling** is the cost of a pause in the typing. The squares are
    /// a quarter of a degree, and the circle's box with their reach is 12 to
    /// 20 of them at 47°N at the floor and 35 to 48 at the ceiling, by where
    /// the map stands on the grid. Each is read off the device at every pause
    /// and fetched once in thirty days, and around Stuttgart, the busiest
    /// ground measured, a square is a tenth of a megabyte — see
    /// ``TrailCellLibrary/maximumCellsPerRequest``. One over Budapest's hills
    /// is 168 KB, and was read in 1.8 ms on 2026-12-03 by an optimized build
    /// on an Apple silicon Mac. The *Community* tab's own ceiling, twice this,
    /// is for a search somebody asked for by tapping, and a map zoomed out to
    /// a country is looked in around its middle rather than not at all.
    static let titleSearchRadiusMeters: ClosedRange<Double> = 25_000...50_000

    /// The part of the map a typed name is looked for in, around the middle of
    /// `region`: see ``titleSearchRadiusMeters``.
    ///
    /// A circle, with no ``CommunitySearchArea/visibleSpan``: a name is looked
    /// for around the map, not only on the part of it above the sheet, which
    /// the search field has just covered.
    static func titleSearchArea(for region: MKCoordinateRegion) -> CommunitySearchArea {
        let visible = visibleRadiusMeters(for: region)
        let radius = visible.isFinite
            ? min(max(visible, titleSearchRadiusMeters.lowerBound), titleSearchRadiusMeters.upperBound)
            : titleSearchRadiusMeters.lowerBound
        return CommunitySearchArea(coordinate: region.center, radiusMeters: radius)
    }
}
