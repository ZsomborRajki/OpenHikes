//
//  MapCoordinator+AreaSearchRegion.swift
//  OpenHikes
//
//  Which part of the map *Search this area* is about: the part the hiker can
//  see, and not the map's region, which runs on under the sheet.
//  ``focusArea(in:)`` answers the same question for the camera.
//
//  A settle measures above the sheet's **middle detent**, wherever the sheet
//  is, because that is where a list is read, and the requests made from inside
//  the sheet are made with it raised.
//
//  A pill's tap measures above the sheet **where it is**, when that is lower,
//  because a pill can be tapped with the sheet down and nearly the whole map in
//  view. A sheet above the middle detent counts as the middle one.

import Algorithms
import MapKit
import OpenHikesData

extension MapView.Coordinator {
    /// Which reading of the sheet a search region is measured against.
    enum SheetReading {
        /// What a settle uses.
        case atMiddleDetent
        /// What a pill's tap uses.
        case whereItIs
    }

    /// The part of `mapView` the hiker can see, as a region, or the whole map's
    /// when MapKit cannot place a corner of it: a tilted camera can put the far
    /// edge past the horizon.
    func areaSearchRegion(of mapView: MKMapView, sheet: SheetReading) -> MKCoordinateRegion {
        Self.region(covering: searchRect(of: mapView, sheet: sheet), on: mapView) ?? mapView.region
    }

    /// What a pill's tap hands its search: the map above the sheet where it is
    /// now, or above the middle detent when that is past the search's zoom ceiling.
    ///
    /// The pill was enabled by the middle-detent reading, so it has to search
    /// something. A refused region would dim it, and nothing settles again when the
    /// sheet comes back up, so it would stay dimmed until the map is moved.
    ///
    /// `isWithinCeiling` is the search's own test, because the community's ceiling
    /// and the places' differ.
    func areaSearchRegionForTap(
        of mapView: MKMapView,
        within isWithinCeiling: (MKCoordinateRegion) -> Bool
    ) -> MKCoordinateRegion {
        let whereItIs = areaSearchRegion(of: mapView, sheet: .whereItIs)
        if isWithinCeiling(whereItIs) { return whereItIs }
        return areaSearchRegion(of: mapView, sheet: .atMiddleDetent)
    }
}

private extension MapView.Coordinator {
    /// The map nothing is drawn over, in its own points. From the map's top edge
    /// and not the safe area's, unlike ``focusArea(in:)``: the map under the status
    /// bar is visible too.
    func searchRect(of mapView: MKMapView, sheet: SheetReading) -> CGRect {
        var insets = obstructionInsets(in: mapView)
        if sheet == .whereItIs, let top = currentSheetTop(in: mapView) {
            insets.bottom = min(insets.bottom, mapView.bounds.height - top)
        }
        let bounds = mapView.bounds
        return CGRect(
            x: bounds.minX + insets.left,
            y: bounds.minY + insets.top,
            width: max(0, bounds.width - insets.left - insets.right),
            height: max(0, bounds.height - insets.top - insets.bottom)
        )
    }

    /// Where the sheet's top edge is now, in the map's own points, or `nil` when
    /// there is no sheet over the map or its reading is off the map.
    func currentSheetTop(in mapView: MKMapView) -> CGFloat? {
        guard sidePanelInset == 0,
              let top = sheetMetrics?.topY,
              top > 0, top <= mapView.bounds.height
        else { return nil }
        return top
    }

    /// The smallest region holding every corner of `rect`, or `nil` when one of
    /// them is not a place.
    ///
    /// Not a share of `MKMapView.region`, which MapKit measures inside the map's
    /// layout margins. All four corners, for a map the hiker has turned, and
    /// longitudes from the middle the short way round, for one across the date
    /// line.
    static func region(covering rect: CGRect, on mapView: MKMapView) -> MKCoordinateRegion? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        let middle = mapView.convert(CGPoint(x: rect.midX, y: rect.midY), toCoordinateFrom: mapView)
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
        ].map { mapView.convert($0, toCoordinateFrom: mapView) }
        guard CLLocationCoordinate2DIsValid(middle), corners.allSatisfy(CLLocationCoordinate2DIsValid) else {
            return nil
        }
        let latitudes = corners.map(\.latitude)
        let longitudeOffsets = corners.map { corner in
            RouteGeometry.normalizedLongitudeDelta(corner.longitude - middle.longitude)
        }
        guard let (south, north) = latitudes.minAndMax(),
              let (west, east) = longitudeOffsets.minAndMax(),
              north > south, east > west
        else { return nil }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (south + north) / 2,
                longitude: RouteGeometry.normalizedLongitude(middle.longitude + (west + east) / 2)
            ),
            span: MKCoordinateSpan(latitudeDelta: north - south, longitudeDelta: east - west)
        )
    }
}
