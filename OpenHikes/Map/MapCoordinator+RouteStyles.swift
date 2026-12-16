//
//  MapCoordinator+RouteStyles.swift
//  OpenHikes
//
//  How a route is drawn: the line itself, and the qualified stretches — the
//  inferred ones over it, and the paused ones in the gaps it leaves at each
//  pause — both derived from the route's own tint and width so they cannot
//  drift from the line they belong to.
//
//  Split out of `MapCoordinator.swift` for the reason the highlight dot and
//  the walk's stretches were: that file is the observation plumbing, and it
//  had reached its length. Internal rather than private, which is what a
//  file split costs in Swift — `rendererFor` next door is what calls these.
//

import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    /// Faded, but well clear of the basemap: a stretch the app is less
    /// sure about still has to be followable on a printed-looking map.
    private static let inferredRouteAlpha: CGFloat = 0.55
    /// The dashed line is drawn a little wider than the solid one so that
    /// fading it doesn't also make it thinner to the eye.
    private static let inferredRouteWidthFactor: CGFloat = 1.35
    private static let inferredRouteDashPattern: [Int] = [2, 7]
    /// A pause is drawn fainter still than an inferred stretch: the app
    /// has no claim at all about this ground, not merely a weak one.
    private static let pausedRouteAlpha: CGFloat = 0.4
    /// Dotted where the inferred line is dashed, which is what separates
    /// the two at a glance on a route that carries both.
    private static let pausedRouteDashPattern: [Int] = [1, 6]

    /// The outline of the lines nobody styles — the trail being drawn, a
    /// recording's, the library's and, over a map drawn light, the shared
    /// hikes' — which is every hike's border until its owner picks one, so
    /// all the lines on a map read against the basemap alike.
    static var defaultBorderColor: CGColor {
        #if os(macOS)
        NSColor(RouteStyle.defaultBorder).cgColor
        #else
        UIColor(RouteStyle.defaultBorder).cgColor
        #endif
    }

    /// An outline that stands off the map as it is drawn: the black of
    /// ``defaultBorderColor`` over a map drawn light, and white over one
    /// drawn dark — OpenHikes Dark and OpenHikes Terrain Dark at every hour,
    /// and Apple's maps while the phone is dark, whose chrome follows it
    /// (``MapChrome``). Black round a line on a dark page is all but the
    /// page's own colour, so the line drew as if it had no outline.
    ///
    /// Resolved against the map's appearance, never the app's, for the
    /// reason `MapTrailDraftTint.swift` gives, so whatever wears it is drawn
    /// again when the map turns over.
    static func mapBorderColor(on mapView: MKMapView) -> CGColor {
        #if canImport(UIKit)
        mapTraits(of: mapView).userInterfaceStyle == .dark ? UIColor(Color.white).cgColor : defaultBorderColor
        #else
        defaultBorderColor
        #endif
    }

    /// Cuts the route line at its pauses, or forgets the cut with `nil`.
    ///
    /// A paused leg is not trail (#962), so the line is stroked run by run and
    /// only the dotted stretch crosses a pause (#1034). The overlay stays the
    /// whole route — see `DirectionalPolylineRenderer+Pauses.swift` — so this
    /// keeps only what its renderer is handed.
    func cutRoute(_ route: DisplayedRoute?) {
        let runs = route?.runs
        routePausedLegs = Set(runs?.pausedLegs ?? [])
        guard let route, let runs, runs.isPaused else {
            routeRuns = []
            return
        }
        routeRuns = runs.walkedRuns.map { run in
            MKPolyline(coordinates: Array(route.coordinates[run]), count: run.count)
        }
    }

    /// Applies the current tint (with its alpha), width, line pattern and
    /// border to the route line. Everything the pattern decides is an
    /// ordinary stroke property except the chevrons, which the renderer
    /// draws itself — as it does the border, which MapKit has no property for.
    func applyStyle(to renderer: MKPolylineRenderer) {
        #if os(macOS)
        renderer.strokeColor = NSColor(routeTint)
        #else
        renderer.strokeColor = UIColor(routeTint)
        #endif
        renderer.lineWidth = CGFloat(routeWidth)
        renderer.lineJoin = .round
        renderer.lineCap = routePattern.lineCap
        let dashes = routePattern.dashLengths(forWidth: routeWidth)
        // `lineDashPattern` is an `[NSNumber]?`; an empty array is not a
        // documented way to say "unbroken", so a solid line clears it.
        // swiftlint:disable:next legacy_objc_type
        renderer.lineDashPattern = dashes.isEmpty ? nil : dashes.map { NSNumber(value: $0) }
        guard let directional = renderer as? DirectionalPolylineRenderer else { return }
        directional.pattern = routePattern
        #if os(macOS)
        directional.borderColor = NSColor(routeBorder).cgColor
        #else
        directional.borderColor = UIColor(routeBorder).cgColor
        #endif
    }

    /// The route's own tint, drawn dashed and faded.
    ///
    /// Deliberately the same colour rather than a warning one: this stretch is
    /// still the hiker's route, and the app's claim about it is weaker, not
    /// alarming. The dash is what carries the meaning — a broken line for the
    /// part of the walk the recording didn't see — and keeping the tint means
    /// a hike recoloured by its owner stays recoloured throughout.
    ///
    /// Left as a plain `MKPolylineRenderer`: the directional chevrons state a
    /// travel direction along the line, which is exactly what isn't known here.
    func inferredRouteRenderer(
        for polyline: MKPolyline
    ) -> MKPolylineRenderer {
        let renderer = MKPolylineRenderer(polyline: polyline)
        applyInferredStyle(to: renderer)
        return renderer
    }

    /// Applies the paused-stretch appearance.
    ///
    /// Built on the inferred one rather than beside it: both are the route's
    /// own tint drawn weakly over ground the line crosses without evidence,
    /// and the hiker should not have to learn two visual languages for that.
    /// The dots and the extra fade are what say which of the two this is —
    /// nobody was watching, versus nobody was asked to.
    ///
    /// Left a plain `MKPolylineRenderer` for the reason the inferred one is:
    /// a direction along this stretch is precisely what isn't known.
    func applyPausedStyle(to renderer: MKPolylineRenderer) {
        applyInferredStyle(to: renderer)
        #if os(macOS)
        renderer.strokeColor = NSColor(routeTint)
            .withAlphaComponent(Self.pausedRouteAlpha)
        #else
        renderer.strokeColor = UIColor(routeTint)
            .withAlphaComponent(Self.pausedRouteAlpha)
        #endif
        // swiftlint:disable:next legacy_objc_type
        renderer.lineDashPattern = Self.pausedRouteDashPattern.map { NSNumber(value: $0) }
        renderer.lineCap = .round
    }

    /// Applies the inferred-stretch appearance, derived from the route's
    /// current tint and width so the two never drift apart.
    func applyInferredStyle(to renderer: MKPolylineRenderer) {
        #if os(macOS)
        renderer.strokeColor = NSColor(routeTint)
            .withAlphaComponent(Self.inferredRouteAlpha)
        #else
        renderer.strokeColor = UIColor(routeTint)
            .withAlphaComponent(Self.inferredRouteAlpha)
        #endif
        renderer.lineWidth = CGFloat(routeWidth) * Self.inferredRouteWidthFactor
        // swiftlint:disable:next legacy_objc_type
        renderer.lineDashPattern = Self.inferredRouteDashPattern.map { NSNumber(value: $0) }
        renderer.lineJoin = .round
        renderer.lineCap = .butt
    }
}
