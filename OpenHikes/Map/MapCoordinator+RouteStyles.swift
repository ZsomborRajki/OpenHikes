//
//  MapCoordinator+RouteStyles.swift
//  OpenHikes
//
//  How a route is drawn: the line itself, the inferred stretches over it, and
//  the paused ones in the gaps it leaves. All of them take the route's own tint
//  and width, so they cannot drift from the line they belong to.
//

import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    /// Faded, but still followable: the app is only less sure of it.
    private static let inferredRouteAlpha: CGFloat = 0.55
    /// A little wider than the solid line, so fading it doesn't make it look
    /// thinner.
    private static let inferredRouteWidthFactor: CGFloat = 1.35
    private static let inferredRouteDashPattern: [Int] = [2, 7]
    /// Fainter still: the app has no claim at all about this ground.
    private static let pausedRouteAlpha: CGFloat = 0.4
    /// Dotted where the inferred line is dashed, which tells the two apart.
    private static let pausedRouteDashPattern: [Int] = [1, 6]

    /// The outline over a map drawn light, unless the owner picked a border: see
    /// ``mapBorderColor(on:)``.
    static var defaultBorderColor: CGColor { borderColor(RouteStyle.defaultBorder(onDarkMap: false)) }

    static func borderColor(_ border: Color) -> CGColor {
        #if os(macOS)
        NSColor(border).cgColor
        #else
        UIColor(border).cgColor
        #endif
    }

    /// Cuts the route line at its pauses, or forgets the cut with `nil`. The
    /// overlay stays the whole route: see
    /// `DirectionalPolylineRenderer+Pauses.swift`.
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

    /// Applies the current tint, width, line pattern and border to the route line.
    /// The chevrons and the border are the renderer's own to draw.
    func applyStyle(to renderer: MKPolylineRenderer, on mapView: MKMapView) {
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
        directional.borderColor = routeBorder.map(Self.borderColor) ?? Self.mapBorderColor(on: mapView)
    }

    /// The route's own tint, dashed and faded. The same color and not a warning
    /// one, because this is still the hiker's route.
    ///
    /// A plain `MKPolylineRenderer`: chevrons state a direction of travel, which
    /// is what isn't known here.
    func inferredRouteRenderer(
        for polyline: MKPolyline
    ) -> MKPolylineRenderer {
        let renderer = MKPolylineRenderer(polyline: polyline)
        applyInferredStyle(to: renderer)
        return renderer
    }

    /// Applies the paused-stretch appearance: the inferred one's idea, dotted and
    /// fainter, and without chevrons for the same reason.
    func applyPausedStyle(to renderer: MKPolylineRenderer) {
        #if os(macOS)
        let tint = NSColor(routeTint)
        #else
        let tint = UIColor(routeTint)
        #endif
        Self.applyPausedStyle(to: renderer, tint: tint, lineWidth: CGFloat(routeWidth))
    }

    #if os(macOS)
    typealias LineColor = NSColor
    #else
    typealias LineColor = UIColor
    #endif

    /// ``applyPausedStyle(to:)`` for a line of any tint and width: a recording's.
    static func applyPausedStyle(to renderer: MKPolylineRenderer, tint: LineColor, lineWidth: CGFloat) {
        renderer.strokeColor = tint.withAlphaComponent(Self.pausedRouteAlpha)
        renderer.lineWidth = lineWidth * Self.inferredRouteWidthFactor
        renderer.lineJoin = .round
        // swiftlint:disable:next legacy_objc_type
        renderer.lineDashPattern = Self.pausedRouteDashPattern.map { NSNumber(value: $0) }
        renderer.lineCap = .round
    }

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
