//
//  MapTrailDraftTint.swift
//  OpenHikes
//
//  The color the trail being drawn is drawn in, taken from the map and not
//  from the app.
//
//  Over the raster tiles the map is forced light
//  (`MapView.applyTileSource(to:_:)`), and UIKit's chrome on it follows. A
//  renderer's stroke and a layer's `CGColor` do not: they resolve against the
//  app's appearance, which would put a dark-mode phone's bright green over
//  light tiles. So each is resolved against the map view's own traits here,
//  and redrawn when those change.
//

import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    #if canImport(UIKit)
    /// The accent color as this map is showing it: deep green over light tiles,
    /// bright green over Apple's map in dark mode.
    ///
    /// **The asset, not `Color.accentColor`.** That one bridges to the view's
    /// tint, and UIKit grays every tint behind a presented sheet. A pin made
    /// while the search sheet is still over the map would come out gray and
    /// stay gray, because nothing un-dims a `CGColor` when the sheet goes.
    static func trailDraftTint(on mapView: MKMapView) -> UIColor {
        accentAsset.resolvedColor(with: mapTraits(of: mapView))
    }

    /// What is written on that accent: the number inside a pin. The page's own
    /// color, because white on the bright green of a dark map is only 1.5 to 1.
    static func trailDraftInk(on mapView: MKMapView) -> UIColor {
        UIColor.systemBackground.resolvedColor(with: mapTraits(of: mapView))
    }

    /// The appearance the map is showing, or about to: its override where it
    /// has one, because the traits take that in only on the next layout pass.
    /// Whatever else draws a resolved color over the map resolves it here too
    /// (`MapCoordinator+CountryOutlines.swift`).
    static func mapTraits(of mapView: MKMapView) -> UITraitCollection {
        let override = mapView.overrideUserInterfaceStyle
        return override == .unspecified
            ? mapView.traitCollection
            : mapView.traitCollection.modifyingTraits { $0.userInterfaceStyle = override }
    }

    /// The accent color from the asset, unresolved, for a view that resolves it
    /// against the map by itself.
    static var accentAsset: UIColor {
        UIColor(named: "AccentColor") ?? UIColor(Color.accentColor)
    }

    /// Redraws the trail being drawn in the color the map now calls for. Only
    /// what holds a resolved color: the travel-time bubbles are views and
    /// resolve on their own, and a leg or pin not yet drawn takes the color
    /// when MapKit asks for one.
    func refreshTrailDraftTint(on mapView: MKMapView) {
        let tint = Self.trailDraftTint(on: mapView)
        for line in trailDraftOverlays {
            guard let renderer = mapView.renderer(for: line) as? MKPolylineRenderer else { continue }
            renderer.strokeColor = tint
            renderer.setNeedsDisplay()
        }
        let alternative = tint.withAlphaComponent(Self.alternativeLineAlpha)
        for line in trailDraftRouteChoices.lines {
            guard let renderer = mapView.renderer(for: line) as? MKPolylineRenderer else { continue }
            renderer.strokeColor = alternative
            renderer.setNeedsDisplay()
        }
        for pin in trailDraftAnnotations {
            guard let view = mapView.view(for: pin) else { continue }
            view.layer.backgroundColor = tint.cgColor
            // Its number and its ring are resolved colors too.
            furnishTrailDraftPin(view, for: pin, on: mapView)
        }
        if let line = trailDraftPreview.line,
           let renderer = mapView.renderer(for: line) as? MKPolylineRenderer {
            renderer.strokeColor = tint
            renderer.setNeedsDisplay()
        }
    }

    /// Keeps the draft's color following the map's appearance: the map's
    /// override when the hiker changes tiles, and the phone's when Apple's own
    /// map is drawn.
    func observeTrailDraftTint(on mapView: MKMapView) {
        mapView.registerForTraitChanges(
            [UITraitUserInterfaceStyle.self]
        ) { [weak self] (map: MKMapView, _: UITraitCollection) in
            self?.refreshTrailDraftTint(on: map)
        }
    }
    #endif
}
