//
//  MapTrailDraftRouteChoices.swift
//  OpenHikes
//
//  The other routes a leg could take, and how long each one takes, drawn as
//  Apple Maps draws them: wider, paler lines under the accent one, and a tap
//  on one draws that instead.
//
//  **One bubble per route, not one per leg.** The route drawn carries the
//  whole trip's time, halfway along its longest leg
//  (``MapView/Coordinator/routeTimeAnchor(for:)``). Each alternative carries
//  the whole trip's time *with that way taken*, so the choice is made on what
//  the trip costs.
//
//  **Hidden while a stop is dragged**, because the alternatives and times are
//  about the shape the line had.
//

import Algorithms
import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Which leg an alternative line belongs to, and which of its alternatives it
/// is. Beside the overlay, keyed by identity, so that the draft's lines stay
/// plain `MKPolyline`s.
nonisolated struct TrailDraftRouteChoice: Equatable, Sendable {
    let legIndex: Int
    let alternativeIndex: Int
}

/// What the map has drawn of the route choices.
struct TrailDraftRouteChoiceLayer {
    var lines: [MKPolyline] = []
    var choices: [ObjectIdentifier: TrailDraftRouteChoice] = [:]
    var times: [TrailDraftTravelTimeAnnotation] = []
    /// A spinner on each leg still being routed
    /// (`MapTrailDraftRoutingBadge.swift`).
    var routing: [TrailDraftRoutingAnnotation] = []
}

/// How long the trip takes: the bubble on the line.
final class TrailDraftTravelTimeAnnotation: NSObject, MKAnnotation {
    static let reuseIdentifier = "trailDraftTravelTime"

    @objc dynamic let coordinate: CLLocationCoordinate2D
    /// `nil` for the route drawn; what a tap chooses for one on offer.
    let choice: TrailDraftRouteChoice?
    /// The whole trip's time: by the route drawn, or with this alternative in
    /// place of its leg.
    let travelTime: TimeInterval

    @objc var title: String? { HikeFormat.travelTime(travelTime) }
    @objc let subtitle: String? = nil

    init(coordinate: CLLocationCoordinate2D, choice: TrailDraftRouteChoice?, travelTime: TimeInterval) {
        self.coordinate = coordinate
        self.choice = choice
        self.travelTime = travelTime
    }

    var spokenDescription: String {
        let time = HikeFormat.spokenTravelTime(travelTime)
        return choice == nil
            ? time
            : String(localized: "Alternative route, \(time)")
    }
}

#if os(iOS)
/// The bubble: the time in a capsule, filled for the route drawn and plain for
/// one on offer.
final class TrailDraftTravelTimeView: TravelTimeBubbleView {
    func show(_ annotation: TrailDraftTravelTimeAnnotation) {
        self.annotation = annotation
        let isChosen = annotation.choice == nil
        // The asset and not `Color.accentColor`:
        // ``MapView/Coordinator/trailDraftTint(on:)`` has the reason.
        showTime(annotation.title, fill: isChosen ? MapView.Coordinator.accentAsset : nil)
        // The route's own time never gives way. At `.defaultHigh` it lost its
        // collision with whatever `.required` stood beside it, the start's pin
        // or the hiker's dot, and the alternative's bubble, left alone, read as
        // the route's time.
        displayPriority = isChosen ? .required : .defaultLow
        accessibilityLabel = annotation.spokenDescription
        accessibilityTraits = isChosen ? .staticText : .button
        accessibilityIdentifier = isChosen ? "trail-draft-route-time" : "trail-draft-alternative-time"
    }
}
#endif

extension MapView.Coordinator {
    private static let alternativeLineWidth: CGFloat = 6
    static let alternativeLineAlpha: CGFloat = 0.4

    /// Draws every leg's alternatives, and the bubbles. The route's waits until
    /// no leg is still being routed, because its figure would be a straight
    /// line's.
    ///
    /// The alternatives go **under** the drawn line, which stays on the map
    /// across a commit, so they are inserted below the lowest of its legs.
    ///
    /// Every time is scaled by the route's climb factor
    /// (``TrailDraft/climbFactor(_:)``), so that the bubble says what the
    /// header says.
    func addTrailDraftRouteChoices(
        for legs: [TrailLeg],
        of draft: TrailDraft,
        climb: RouteElevationSummary?,
        to mapView: MKMapView
    ) {
        removeTrailDraftRouteChoices(from: mapView)
        var layer = TrailDraftRouteChoiceLayer()
        let factor = draft.climbFactor(climb)
        let legTimes = legs.map { draft.travelTime(of: $0.path) * factor }
        let tripTime = legTimes.reduce(0, +)
        if !legs.isEmpty, !legs.contains(where: \.snap.isRouting) {
            layer.times.append(TrailDraftTravelTimeAnnotation(
                coordinate: Self.routeTimeAnchor(for: legs),
                choice: nil,
                travelTime: tripTime
            ))
        }
        for (legIndex, leg) in legs.enumerated() where !leg.snap.isRouting {
            for (index, path) in leg.alternatives.enumerated() {
                let coordinates = path.coordinates.map(\.clCoordinate)
                let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
                let choice = TrailDraftRouteChoice(legIndex: legIndex, alternativeIndex: index)
                layer.lines.append(line)
                layer.choices[ObjectIdentifier(line)] = choice
                layer.times.append(TrailDraftTravelTimeAnnotation(
                    coordinate: Self.midpoint(of: path.coordinates),
                    choice: choice,
                    // The trip, less this leg's time, plus this one's.
                    travelTime: tripTime - legTimes[legIndex] + draft.travelTime(of: path) * factor
                ))
            }
        }
        layer.routing = Self.trailDraftRoutingBadges(for: legs)
        trailDraftRouteChoices = layer
        // `overlays(in:)` lists a level bottom first, so the first of the
        // draft's own lines is the one everything goes beneath.
        let lowestLeg = mapView.overlays(in: .aboveLabels).first { overlay in
            (overlay as? MKPolyline).map { trailDraftLegStyles[ObjectIdentifier($0)] != nil } == true
        }
        if let lowestLeg {
            for line in layer.lines { mapView.insertOverlay(line, below: lowestLeg) }
        } else {
            mapView.addOverlays(layer.lines, level: .aboveLabels)
        }
        mapView.addAnnotations(layer.times)
        mapView.addAnnotations(layer.routing)
    }

    func removeTrailDraftRouteChoices(from mapView: MKMapView) {
        let drawn = trailDraftRouteChoices
        if !drawn.lines.isEmpty { mapView.removeOverlays(drawn.lines) }
        if !drawn.times.isEmpty { mapView.removeAnnotations(drawn.times) }
        if !drawn.routing.isEmpty { mapView.removeAnnotations(drawn.routing) }
        trailDraftRouteChoices = TrailDraftRouteChoiceLayer()
    }

    /// The alternative under a tap, unless the drawn route is at least as
    /// close.
    func trailDraftAlternative(at point: CGPoint, in mapView: MKMapView) -> TrailDraftRouteChoice? {
        let lines = trailDraftRouteChoices.lines
        guard !lines.isEmpty else { return nil }
        // The drawn legs first, because the earlier of two lines as near wins.
        let drawn = trailDraftOverlays
        guard let hit = nearestLine(to: point, among: drawn + lines, in: mapView), hit >= drawn.count
        else { return nil }
        return trailDraftRouteChoices.choices[ObjectIdentifier(lines[hit - drawn.count])]
    }

    func trailDraftAlternativeRenderer(for polyline: MKPolyline, on mapView: MKMapView) -> MKPolylineRenderer? {
        guard trailDraftRouteChoices.choices[ObjectIdentifier(polyline)] != nil else { return nil }
        let renderer = MKPolylineRenderer(polyline: polyline)
        #if os(macOS)
        renderer.strokeColor = NSColor(Color.accentColor).withAlphaComponent(Self.alternativeLineAlpha)
        #else
        renderer.strokeColor = Self.trailDraftTint(on: mapView).withAlphaComponent(Self.alternativeLineAlpha)
        #endif
        renderer.lineWidth = Self.alternativeLineWidth
        renderer.lineJoin = .round
        renderer.lineCap = .round
        return renderer
    }

    func trailDraftTravelTimeView(
        for annotation: TrailDraftTravelTimeAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView {
        #if os(iOS)
        let view = mapView.reusableView(
            TrailDraftTravelTimeView.self,
            for: annotation,
            reuseIdentifier: TrailDraftTravelTimeAnnotation.reuseIdentifier
        )
        view.show(annotation)
        return view
        #else
        MKAnnotationView(annotation: annotation, reuseIdentifier: nil)
        #endif
    }

    /// Where the route's own bubble sits: halfway along its longest leg.
    ///
    /// **Not halfway along the whole route**, where a stop so often is: MapKit
    /// settles a collision with the stop's pin by hiding the bubble. The middle
    /// of the longest leg is as far from a stop as the route allows.
    static func routeTimeAnchor(for legs: [TrailLeg]) -> CLLocationCoordinate2D {
        let longest = legs.max { $0.distanceMeters < $1.distanceMeters }
        return midpoint(of: longest?.coordinates ?? [])
    }

    /// Halfway along a shape by distance: on the part of an alternative that
    /// differs, and not at an end it shares.
    static func midpoint(of shape: [RouteCoordinate]) -> CLLocationCoordinate2D {
        let points = shape.map(\.clCoordinate)
        guard let first = points.first else { return kCLLocationCoordinate2DInvalid }
        let lengths = points.adjacentPairs().map { RouteGeometry.distanceMeters(from: $0, to: $1) }
        var remaining = lengths.reduce(0, +) / 2
        for (index, length) in lengths.enumerated() {
            guard remaining > length else {
                return RouteGeometry.interpolate(
                    from: points[index],
                    to: points[index + 1],
                    fraction: length > 0 ? remaining / length : 0
                )
            }
            remaining -= length
        }
        return points.last ?? first
    }
}
