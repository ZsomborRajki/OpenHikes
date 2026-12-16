//
//  MapCoordinator+LineOutlines.swift
//  OpenHikes
//
//  The outline of every line nobody picked one for: the shared hikes', the
//  hiker's library, the trail being drawn, a recording's, and the selected
//  hike's until its owner picks a border. Each is outlined so that it reads
//  against the map under it, and the map decides the colour: black over a
//  map drawn light, white over one drawn dark
//  (``RouteStyle/defaultBorder(onDarkMap:)``).
//
//  They were all black. Over OpenHikes Dark and OpenHikes Terrain Dark that
//  black is all but the page's own colour, so the lines looked as if they had
//  no outline at all. The selected hike stayed black after the others turned
//  white, so a trail opened from the list, or kept from a shared one, lost
//  its outline as it was selected. Only a border its owner did pick stays as
//  it is, black included: that colour is theirs, as its tint is.
//
//  The colour is resolved against the map's appearance, never the app's,
//  for the reason `MapTrailDraftTint.swift` gives: a dark phone over the
//  OpenHikes map, which draws a light page at every hour, still wants black.
//  And the map turns over under lines already drawn, either way the trail
//  maker's colour hears of it: another map chosen, which moves the map's
//  override, or the phone turning under Apple's map, which follows it. A
//  renderer holds the colour it was given, so each of these lines is kept
//  where one observer of that change can reach it, and is drawn again.
//

import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    /// An outline that stands off the map as it is drawn: black over a map
    /// drawn light, and white over one drawn dark — OpenHikes Dark and
    /// OpenHikes Terrain Dark at every hour, and Apple's maps while the phone
    /// is dark, whose chrome follows it (``MapChrome``). See the file header.
    static func mapBorderColor(on mapView: MKMapView) -> CGColor {
        #if canImport(UIKit)
        borderColor(RouteStyle.defaultBorder(onDarkMap: mapTraits(of: mapView).userInterfaceStyle == .dark))
        #else
        defaultBorderColor
        #endif
    }

    /// Outlines `renderer` in the colour that stands off this map, at
    /// `alpha`, and keeps it outlined so for as long as it is drawn.
    func outlineByTheMap(_ renderer: BorderedPolylineRenderer, on mapView: MKMapView, alpha: CGFloat = 1) {
        let color = Self.mapBorderColor(on: mapView)
        renderer.borderColor = alpha < 1 ? color.copy(alpha: alpha) : color
        mapOutlinedLines.add(renderer)
    }

    /// Keeps the outlines following the map's appearance for as long as the
    /// map lives. See the file header.
    func observeLineOutlines(on mapView: MKMapView) {
        #if os(iOS)
        mapView.registerForTraitChanges(
            [UITraitUserInterfaceStyle.self]
        ) { [weak self] (map: MKMapView, _: UITraitCollection) in
            self?.restyleLineOutlines(on: map)
        }
        #endif
    }

    /// Draws every outline the map decides again in the colour it now calls
    /// for, each at the strength it had. A line MapKit has not asked to draw
    /// yet is outlined when it does; one whose outline already matches is
    /// left alone, so a change of map that keeps the appearance draws
    /// nothing again.
    func restyleLineOutlines(on mapView: MKMapView) {
        let color = Self.mapBorderColor(on: mapView)
        for renderer in mapOutlinedLines.allObjects {
            guard let border = renderer.borderColor,
                  let restyled = color.copy(alpha: border.alpha),
                  restyled != border
            else { continue }
            renderer.borderColor = restyled
            renderer.setNeedsDisplay()
        }
        libraryMap.renderer?.setBorderColor(color)
        // The selected hike's line, unless its owner picked a border.
        guard routeBorder == nil, let selected = routeRenderer as? DirectionalPolylineRenderer,
              selected.borderColor != color
        else { return }
        selected.borderColor = color
        selected.setNeedsDisplay()
    }
}
