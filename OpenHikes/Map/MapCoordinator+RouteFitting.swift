//
//  MapCoordinator+RouteFitting.swift
//  OpenHikes
//
//  Putting something on screen: which part of the map counts as "on screen",
//  measured once for every camera move.
//
//  Something is always drawn over part of the map, ``MapSheet`` or
//  ``MapSidePanel``, so ``obstructionInsets(in:)`` says how much and on which
//  physical edge. The sheet is measured at its **middle** detent and not where
//  it is: every path that moves the camera also puts it there, through
//  ``SheetPresentation/makeRoomForTheMap()``, and its current top would be the
//  height it is animating away from.
//
//  MapKit adds its layout margins to the padding it is given: see
//  ``setVisible``.
//

import MapKit
import OpenHikesData

extension MapView.Coordinator {
    func fitToCurrentRoute(_ mapView: MKMapView, animated: Bool) {
        guard let polyline = routeOverlay else { return }
        fit(polyline.boundingMapRect, on: mapView, animated: animated)
    }

    /// Puts `rect` on screen inside the route padding and the focus area.
    func fit(_ rect: MKMapRect, on mapView: MKMapView, animated: Bool) {
        var insets = obstructionInsets(in: mapView)
        insets.top += Self.routeInsets.top
        insets.bottom += Self.routeInsets.bottom
        insets.left += Self.routeInsets.left
        insets.right += Self.routeInsets.right
        setVisible(rect, on: mapView, edgePadding: insets, animated: animated)
    }

    /// Shows `region` inside the focus area, with no padding of its own: whoever
    /// chose the region framed it already. Not through `setRegion`, which takes
    /// no edge padding.
    func show(_ region: MKCoordinateRegion, on mapView: MKMapView, animated: Bool) {
        setVisible(
            region.mapRect,
            on: mapView,
            edgePadding: obstructionInsets(in: mapView),
            animated: animated
        )
    }

    /// How much of the map is covered, per physical edge: by the panel or by the
    /// sheet, never both.
    func obstructionInsets(in mapView: MKMapView) -> MapEdgeInsets {
        var insets = MapEdgeInsets()
        #if canImport(UIKit)
        if sidePanelInset > 0 {
            // MapKit's padding is in physical edges and the panel's is leading,
            // inside the safe area.
            if mapView.effectiveUserInterfaceLayoutDirection == .rightToLeft {
                insets.right += sidePanelInset + mapView.safeAreaInsets.right
            } else {
                insets.left += sidePanelInset + mapView.safeAreaInsets.left
            }
        } else {
            insets.bottom += sheetOccupiedHeight(in: mapView)
        }
        #endif
        return insets
    }

    /// How much of the map's height the sheet takes at its middle detent, as
    /// ``SheetMetrics/middleRestY`` measured it, or a guess until it has.
    private func sheetOccupiedHeight(in mapView: MKMapView) -> CGFloat {
        let height = mapView.bounds.height
        guard let restY = sheetMetrics?.middleRestY, restY > 0, restY < height else {
            return height * Self.assumedMiddleDetentShare
        }
        return height - restY
    }

    /// Applies `edgePadding`, less what MapKit adds back.
    ///
    /// `setVisibleMapRect(_:edgePadding:animated:)` measures the padding from the
    /// map's layout margins, and ``MapView`` has already put the panel's width in
    /// the leading one. Unsubtracted, the panel is paid for twice and leaves no
    /// viewport, which MapKit answers with the route off screen.
    ///
    /// Clamped too, because padding larger than the view is undefined, and a
    /// sheet's height and a route's air know nothing of each other.
    private func setVisible(
        _ rect: MKMapRect,
        on mapView: MKMapView,
        edgePadding: MapEdgeInsets,
        animated: Bool
    ) {
        let padding = Self.residualPadding(edgePadding, on: mapView)
        mapView.setVisibleMapRect(rect, edgePadding: padding.platformInsets, animated: animated)
    }

    /// What ``setVisible`` hands MapKit: the padding less the margins, clamped to
    /// the box MapKit frames into.
    private static func residualPadding(_ edgePadding: MapEdgeInsets, on mapView: MKMapView) -> MapEdgeInsets {
        let margins = layoutMargins(of: mapView)
        let residual = MapEdgeInsets(
            top: max(0, edgePadding.top - margins.top),
            left: max(0, edgePadding.left - margins.left),
            bottom: max(0, edgePadding.bottom - margins.bottom),
            right: max(0, edgePadding.right - margins.right)
        )
        let framed = CGSize(
            width: max(0, mapView.bounds.width - margins.left - margins.right),
            height: max(0, mapView.bounds.height - margins.top - margins.bottom)
        )
        return clamped(residual, toFit: framed)
    }

    /// The middle of the focus area, in the map's own points, by the arithmetic
    /// ``setVisible`` hands MapKit, so a pin standing here and a region shown
    /// agree to the point.
    func focusPoint(in mapView: MKMapView) -> CGPoint {
        let area = focusArea(in: mapView)
        return CGPoint(x: area.midX, y: area.midY)
    }

    /// The part of the map nothing is drawn over, in the map's own points.
    func focusArea(in mapView: MKMapView) -> CGRect {
        let margins = Self.layoutMargins(of: mapView)
        let padding = Self.residualPadding(obstructionInsets(in: mapView), on: mapView)
        let bounds = mapView.bounds
        let left = bounds.minX + margins.left + padding.left
        let right = bounds.maxX - margins.right - padding.right
        let top = bounds.minY + margins.top + padding.top
        let bottom = bounds.maxY - margins.bottom - padding.bottom
        return CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
    }

    func carryOut(_ move: MapController.Command.Move, on mapView: MKMapView) {
        switch move {
        case .fitRoute: fitToCurrentRoute(mapView, animated: true)
        case .show(let region): show(region, on: mapView, animated: true)
        case .reveal(let spot): slideIntoView(spot, on: mapView, clearance: Self.revealedSpotClearance)
        case .followUser: mapView.setUserTrackingMode(.follow, animated: true)
        }
    }

    /// How far inside the focus area a revealed spot has to stand to count as in
    /// view: the height of a Commons thumbnail, which stands on its spot.
    static let revealedSpotClearance: CGFloat = 44

    /// Slides the map, at the zoom it is at, so `coordinate` stands in the middle
    /// of the part nothing is drawn over, or does nothing when it already stands
    /// `clearance` points inside it. Measured on the map as drawn, so a map the
    /// hiker has turned slides the right way.
    ///
    /// On a tilted map either end can be past the horizon, where MapKit answers
    /// with a non-finite point or an invalid coordinate, and `setCenter` raises
    /// on one.
    func slideIntoView(
        _ coordinate: CLLocationCoordinate2D,
        on mapView: MKMapView,
        clearance: CGFloat
    ) {
        let point = mapView.convert(coordinate, toPointTo: mapView)
        guard point.x.isFinite, point.y.isFinite else { return }
        let area = focusArea(in: mapView)
        let clear = area.insetBy(dx: clearance, dy: clearance)
        guard !clear.isEmpty, !clear.contains(point) else { return }
        let center = CGPoint(
            x: mapView.bounds.midX + point.x - area.midX,
            y: mapView.bounds.midY + point.y - area.midY
        )
        let target = mapView.convert(center, toCoordinateFrom: mapView)
        guard CLLocationCoordinate2DIsValid(target) else { return }
        mapView.setCenter(target, animated: true)
    }

    /// The map's own layout margins, per physical edge. Read rather than worked
    /// out from ``sidePanelInset``, because the getter adds the safe area, and
    /// that is what MapKit frames into.
    private static func layoutMargins(of mapView: MKMapView) -> MapEdgeInsets {
        #if canImport(UIKit)
        let margins = mapView.directionalLayoutMargins
        let rightToLeft = mapView.effectiveUserInterfaceLayoutDirection == .rightToLeft
        return MapEdgeInsets(
            top: margins.top,
            left: rightToLeft ? margins.trailing : margins.leading,
            bottom: margins.bottom,
            right: rightToLeft ? margins.leading : margins.trailing
        )
        #else
        // `NSView` has no layout margins, so there is nothing to take off.
        return MapEdgeInsets()
        #endif
    }

    /// Scales `insets` down, per axis, until they leave at least
    /// ``minimumViewport`` points of map between them.
    static func clamped(_ insets: MapEdgeInsets, toFit size: CGSize) -> MapEdgeInsets {
        var result = insets
        let horizontal = insets.left + insets.right
        if horizontal > 0, horizontal > size.width - minimumViewport {
            let scale = max(0, size.width - minimumViewport) / horizontal
            result.left *= scale
            result.right *= scale
        }
        let vertical = insets.top + insets.bottom
        if vertical > 0, vertical > size.height - minimumViewport {
            let scale = max(0, size.height - minimumViewport) / vertical
            result.top *= scale
            result.bottom *= scale
        }
        return result
    }

    /// The least map a camera move leaves itself, on either axis: a floor, not a
    /// layout decision.
    static let minimumViewport: CGFloat = 80

    /// What share of the map's height the sheet is assumed to take at its middle
    /// detent before one has been measured. The larger of the two measured, so a
    /// route is whole on screen rather than behind the sheet.
    static let assumedMiddleDetentShare: CGFloat = 0.57
}

/// Edge padding for a camera move, in points, per physical edge. A type of the
/// app's own so the arithmetic above compiles on macOS too.
struct MapEdgeInsets: Equatable {
    var top: CGFloat = 0
    var left: CGFloat = 0
    var bottom: CGFloat = 0
    var right: CGFloat = 0

    #if os(macOS)
    var platformInsets: NSEdgeInsets {
        NSEdgeInsets(top: top, left: left, bottom: bottom, right: right)
    }
    #else
    var platformInsets: UIEdgeInsets {
        UIEdgeInsets(top: top, left: left, bottom: bottom, right: right)
    }
    #endif
}

extension MKCoordinateRegion {
    /// This region as a map rect. The top and bottom are projected, because a
    /// degree of latitude is a different number of map points everywhere.
    ///
    /// The width is measured east from the west edge, so a region across the
    /// antimeridian runs on past the world's east edge, as MapKit spells one: its
    /// east corner would lie past 180°, where `MKMapPoint` has no answer. A span
    /// wider than the world is cut before the west edge is placed, or the rect
    /// would lose the region's center.
    var mapRect: MKMapRect {
        let longitudeSpan = min(span.longitudeDelta, 360)
        let west = RouteGeometry.normalizedLongitude(center.longitude - longitudeSpan / 2)
        let northWest = MKMapPoint(
            CLLocationCoordinate2D(latitude: center.latitude + span.latitudeDelta / 2, longitude: west)
        )
        let southWest = MKMapPoint(
            CLLocationCoordinate2D(latitude: center.latitude - span.latitudeDelta / 2, longitude: west)
        )
        return MKMapRect(
            x: northWest.x,
            y: min(northWest.y, southWest.y),
            width: longitudeSpan / 360 * MKMapSize.world.width,
            height: abs(southWest.y - northWest.y)
        )
    }
}
