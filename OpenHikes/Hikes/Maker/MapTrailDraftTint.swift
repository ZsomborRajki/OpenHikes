//
//  MapTrailDraftTint.swift
//  OpenHikes
//
//  The colour the trail being drawn is drawn in, taken from the map rather
//  than from the app.
//
//  The maker draws in the accent colour, which has a dark variant — a bright
//  green meant for dark surfaces. Over the raster tiles the map is forced
//  light (see `MapView.applyTileSource(to:_:)`), because every one of them
//  draws a light page at every hour, and the UIKit chrome on the map follows
//  that: the tracking glyph and the travel-time bubble come out the deep
//  green. The polyline renderers and the pins' layers did not. A renderer's
//  stroke and a layer's `CGColor` are resolved against whatever appearance is
//  current when they are drawn, which is the app's, so a dark-mode phone drew
//  the neon line over light OpenStreetMap tiles next to a deep-green button.
//
//  So each of them is resolved against the map view's own traits here, and
//  redrawn when those traits change. One registration covers both ways that
//  happens — the hiker switching tiles, which moves the map's override, and
//  the phone turning over while Apple's own map is drawn, which the map
//  follows — so the neon line is what Apple Maps in dark mode gets and
//  nothing else does.
//

import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    #if canImport(UIKit)
    /// The accent colour as this map is showing it: deep green over light
    /// tiles, bright green over Apple's map in dark mode.
    ///
    /// The override is read before the traits because the traits take it in
    /// on the next layout pass, and a renderer asked for in between would be
    /// resolved against the appearance the map is leaving.
    ///
    /// **The asset, not `Color.accentColor`.** That one bridges to the view's
    /// tint, and UIKit greys every tint behind a presented sheet — so a stop
    /// picked in the search sheet, whose pin is made while that sheet is still
    /// over the map, came out grey and stayed grey: a layer holds a `CGColor`,
    /// and nothing un-dims it when the sheet goes.
    static func trailDraftTint(on mapView: MKMapView) -> UIColor {
        accentAsset.resolvedColor(with: mapTraits(of: mapView))
    }

    /// What is written on that accent: the number inside a pin.
    ///
    /// The page's own colour, as the route list's dots take theirs — white on
    /// the deep green of a light map, black on the bright green of a dark
    /// one. White on both was 1.5 to 1 against the bright green, which left
    /// the numbers unreadable on Apple's map in dark mode, pin 1 among them.
    static func trailDraftInk(on mapView: MKMapView) -> UIColor {
        UIColor.systemBackground.resolvedColor(with: mapTraits(of: mapView))
    }

    /// The appearance the map is showing, or about to: its override where it
    /// has one, read before the traits for the reason above. Whatever else
    /// draws a resolved colour over the map resolves it here too, as
    /// *Offline Maps*' outlines do (`MapCoordinator+CountryOutlines.swift`).
    static func mapTraits(of mapView: MKMapView) -> UITraitCollection {
        let override = mapView.overrideUserInterfaceStyle
        return override == .unspecified
            ? mapView.traitCollection
            : mapView.traitCollection.modifyingTraits { $0.userInterfaceStyle = override }
    }

    /// The accent colour from the asset, unresolved, for a view that resolves
    /// it against the map by itself — see ``trailDraftTint(on:)`` for why the
    /// asset and not `Color.accentColor`.
    static var accentAsset: UIColor {
        UIColor(named: "AccentColor") ?? UIColor(Color.accentColor)
    }

    /// Redraws the trail being drawn in the colour the map now calls for.
    ///
    /// Only what holds a resolved colour: the travel-time bubbles are views on
    /// the map, and resolve against it on their own. A leg or pin with no
    /// renderer or view yet takes the colour when MapKit asks for one.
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
            // Its number and its ring are resolved colours too.
            furnishTrailDraftPin(view, for: pin, on: mapView)
        }
        if let line = trailDraftPreview.line,
           let renderer = mapView.renderer(for: line) as? MKPolylineRenderer {
            renderer.strokeColor = tint
            renderer.setNeedsDisplay()
        }
    }

    /// Keeps the draft's colour following the map's appearance for as long as
    /// the map lives. See the file header.
    func observeTrailDraftTint(on mapView: MKMapView) {
        mapView.registerForTraitChanges(
            [UITraitUserInterfaceStyle.self]
        ) { [weak self] (map: MKMapView, _: UITraitCollection) in
            self?.refreshTrailDraftTint(on: map)
        }
    }
    #endif
}
