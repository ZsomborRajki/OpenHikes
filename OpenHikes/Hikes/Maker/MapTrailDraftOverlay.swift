//
//  MapTrailDraftOverlay.swift
//  OpenHikes
//
//  The line being drawn, and its pins, on the map.
//
//  Every pin carries its number, the two ends included, and its row in the
//  list leads with the same dot: on a hillside that is all that ties them.
//
//  There is one polyline per leg, because the state belongs to the leg:
//
//  - **Solid**: settled and as asked, a leg with *Follow Paths* off included.
//  - **Short dash**: still being routed.
//  - **Long dash**: asked, and straight anyway. It can still be saved.
//
//  A change is diffed against what is drawn, so an answer replaces one line.
//  A drag moves one pin and replaces only the lines it is an end of, found by
//  index: ``MapView/Coordinator/trailDraftOverlays`` stays in leg order.
//

import Algorithms
import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One waypoint, as MapKit wants it.
final class TrailDraftWaypointAnnotation: NSObject, MKAnnotation {
    static let reuseIdentifier = "trailDraftWaypoint"

    /// The stop this pin draws. A tap opens the place sheet on it, and a commit
    /// matches pins by it, so a pin outlives a reorder and a rename.
    let waypointID: UUID

    /// Written to move the pin, under a finger or on a commit: MapKit moves the
    /// view, and nothing is removed and added again.
    @objc dynamic var coordinate: CLLocationCoordinate2D

    /// What the pin was last drawn from.
    private(set) var facts: TrailDraftPinFacts

    /// What this stop is to the route.
    var role: TrailStopRole { facts.role }
    /// Its place in the route, counted from one.
    var number: Int { facts.number }
    /// Whether the route comes back to this pin: the start of a loop, which
    /// wears a ring.
    var returnsHere: Bool { facts.returnsHere }

    init(_ pin: TrailDraftPinFacts) {
        waypointID = pin.waypoint.id
        coordinate = pin.waypoint.clCoordinate
        facts = pin
        title = TrailStopLine.spokenHeading(of: pin.waypoint, as: pin.role)
        subtitle = Self.subtitle(pin)
    }

    /// The row's spoken heading, and what VoiceOver reaches a waypoint by: a
    /// polyline cannot be an accessibility element. Never drawn, because the
    /// pin has no callout.
    ///
    /// Stored and `dynamic`, because MapKit observes both keys. That is how
    /// ``update(from:)`` reaches a pin without taking it off the map.
    @objc private(set) dynamic var title: String?

    /// What it is to the route, how high it stands and how far along it is, or
    /// `nil` when there is nothing to add to the title.
    @objc private(set) dynamic var subtitle: String?

    /// Brings the pin up to what its waypoint now is, writing only what
    /// changed: MapKit acts on each write. Returns whether what is drawn on the
    /// pin itself changed, its number or its ring.
    @discardableResult func update(from pin: TrailDraftPinFacts) -> Bool {
        let redraws = facts.number != pin.number || facts.returnsHere != pin.returnsHere
        let moved = pin.waypoint.clCoordinate
        if coordinate.latitude != moved.latitude || coordinate.longitude != moved.longitude {
            coordinate = moved
        }
        facts = pin
        let newTitle = TrailStopLine.spokenHeading(of: pin.waypoint, as: pin.role)
        if title != newTitle { title = newTitle }
        let newSubtitle = Self.subtitle(pin)
        if subtitle != newSubtitle { subtitle = newSubtitle }
        return redraws
    }

    /// The row's spoken line, word for word. VoiceOver does not read the digit
    /// inside a pin, so the role is said here whenever the title is not it.
    private static func subtitle(_ pin: TrailDraftPinFacts) -> String? {
        let spoken = TrailStopLine.spokenDetail(
            of: pin.waypoint,
            as: pin.role,
            along: pin.distanceAlongLineMeters
        )
        return spoken.isEmpty ? nil : spoken
    }
}

/// What one waypoint's pin should say, read off the draft in one pass.
nonisolated struct TrailDraftPinFacts {
    let waypoint: TrailWaypoint
    let role: TrailStopRole
    /// Its place in the route, counted from one.
    let number: Int
    /// Whether this is the start of a loop.
    var returnsHere = false
    let distanceAlongLineMeters: Double
}

/// Everything a pin or a time bubble says that a leg does not. Compared beside
/// the legs, so that a stop being named, a mode change on a freehand line or a
/// climb landing redraws what it changed.
nonisolated struct TrailDraftDrawnState: Equatable {
    var waypoints: [TrailWaypoint] = []
    var startIsOpen = false
    var returnsToStart = false
    var travelMode = TrailTravelMode.hiking
    /// See ``TrailDraft/travelTime(climb:)``.
    var climb: RouteElevationSummary?

    init() { /* nothing drawn */ }

    @MainActor
    init(_ draft: TrailDraft, climb: RouteElevationSummary?) {
        waypoints = draft.waypoints
        startIsOpen = draft.startIsOpen
        returnsToStart = draft.returnsToStart
        travelMode = draft.travelMode
        self.climb = climb
    }
}

extension MapView.Coordinator {
    /// Where the pins currently are, in leg order.
    var trailDraftCoordinates: [CLLocationCoordinate2D] {
        trailDraftDrawn.waypoints.map(\.clCoordinate)
    }

    static let trailDraftLineWidth: CGFloat = 4
    private static let trailDraftPinDiameter: CGFloat = 24
    private static let trailDraftPinBorderWidth: CGFloat = 2.5
    /// How far outside the pin a loop's ring stands, and how heavy it is.
    private static let trailDraftLoopRingOutset: CGFloat = 5
    private static let trailDraftLoopRingWidth: CGFloat = 2
    /// What the number's label is found by inside a recycled pin.
    static let trailDraftPinNumberTag = 1
    /// How far a pin's number may shrink to fit its dot.
    private static let trailDraftPinDigitShrink: CGFloat = 0.6
    private static let trailDraftPinShadowOpacity: Float = 0.35
    /// Short ticks with wide gaps: provisional at a glance, and not the long
    /// dashes below.
    private static let trailDraftRoutingDashes = [2, 8]
    /// Long dashes, close together: a real line that did not find a path.
    private static let trailDraftDegradedDashes = [10, 6]

    /// Observes the draft and redraws it, then re-registers. One registration
    /// for all of it, because everything here is drawn only while the maker is
    /// up.
    func observeTrailDraft(_ controller: TrailDraftController, on mapView: MKMapView) {
        applyTrailDraft(controller, on: mapView)
        reobserving(self, mapView, controller) {
            _ = controller.isEditing
            _ = controller.droppedPin
            _ = controller.draft.waypoints
            _ = controller.draft.startIsOpen
            _ = controller.draft.returnsToStart
            // The card that is up: its stop is drawn larger, and the line its
            // button would add is dashed (`MapTrailDraftPreview.swift`).
            _ = controller.selection
            _ = controller.draft.travelMode
            _ = controller.draft.legs
            // The drag's only observed half. The coordinate under the finger is
            // deliberately untracked (``TrailDraft``).
            _ = controller.draft.dragRevision
            // The trail's places.
            _ = controller.draft.placeRows
            // The switch that hides them without taking them off the trail.
            _ = controller.finder.filter.placesShown
            // The photographs *Search this area* found, under that switch and
            // their own chip.
            _ = controller.photos.photos
            _ = controller.finder.filter.photosShown
            // The time bubble counts the climb, which lands on its own schedule
            // (``TrailDraftElevation``).
            _ = controller.elevation.summary
        } onChange: { coordinator, map, model in
            coordinator.observeTrailDraft(model, on: map)
        }
    }

    /// Brings the legs, the pins and the route choices on the map up to the
    /// draft, touching only what changed.
    ///
    /// The guard in front of the diff is what lets a moving finger cost one pin
    /// and two lines. It compares the legs, because a leg can change without a
    /// point moving, and then the rest of what a pin or a bubble says.
    private func applyTrailDraft(_ controller: TrailDraftController, on mapView: MKMapView) {
        let draft = controller.draft
        let isDrawing = controller.isEditing
        let legs = isDrawing ? draft.legs : []
        let drawn = isDrawing
            ? TrailDraftDrawnState(draft, climb: controller.elevation.summary)
            : TrailDraftDrawnState()
        let held = isDrawing ? draft.drag : nil
        // Before the guard below, deliberately: places and the sheet's pin
        // change without a leg moving. Each has a guard of its own.
        let showsPlaces = isDrawing && controller.finder.filter.placesShown
        applyTrailDraftPlaces(showsPlaces ? draft.placeRows : [], on: mapView)
        let showsPhotos = showsPlaces && controller.finder.filter.photosShown
        applyTrailDraftPhotos(showsPhotos ? controller.photos.photos : [], on: mapView)
        applyTrailDraftDroppedPin(isDrawing ? controller.droppedPin : nil, on: mapView)
        applyTrailDraftPreview(controller, isDrawing: isDrawing, on: mapView)
        // The maker also takes the strip at the top of the map from the
        // *Community* tab, and hides the tab's pins and lines, which are not
        // the trail being drawn.
        withdrawCommunityForDrawing(isDrawing, on: mapView)
        // And the map's own labels, which a tap may pick only while drawing
        // (`MapTrailDraftFeatures.swift`).
        refreshTrailDraftFeatureSelection(on: mapView)
        guard legs != trailDraftLegs || drawn != trailDraftDrawn else {
            // Nothing has been committed, so this pass is a finger moving.
            applyTrailDraftDrag(held, snapping: draft.snapsToPaths, on: mapView)
            return
        }
        // Every bubble is a leg's time and every grey line a leg's alternative,
        // so a stop being named leaves them where they are.
        let routeChoicesChanged = legs != trailDraftLegs
            || drawn.travelMode != trailDraftDrawn.travelMode
            || drawn.climb != trailDraftDrawn.climb
        trailDraftDrawn = drawn
        // Whatever was bent is about to be drawn from the committed geometry.
        // Cleared before the diff, or the call at the foot of this method would
        // think it had nothing to do.
        trailDraftDrag = nil

        if routeChoicesChanged { removeTrailDraftRouteChoices(from: mapView) }
        syncTrailDraftLegs(legs, on: mapView)
        let distances = draft.distancesAlongLine
        syncTrailDraftPins(
            drawn.waypoints.enumerated().map { index, waypoint in
                TrailDraftPinFacts(
                    waypoint: waypoint,
                    role: draft.role(ofWaypointAt: index),
                    number: index + 1,
                    returnsHere: index == 0 && drawn.returnsToStart,
                    // The two lists can disagree for one observation pass after
                    // an edit.
                    distanceAlongLineMeters: distances.indices.contains(index) ? distances[index] : 0
                )
            },
            on: mapView
        )
        // After the diff, because they go under the drawn line it has kept.
        if routeChoicesChanged, !legs.isEmpty {
            addTrailDraftRouteChoices(for: legs, of: draft, climb: drawn.climb, to: mapView)
        }
        // A drag still held across a commit: an answer for another leg can land
        // under a finger, and the diff has just put the point back.
        applyTrailDraftDrag(held, snapping: draft.snapsToPaths, on: mapView)
    }

    /// Moves one pin and reshapes the one or two legs it is an end of: the
    /// whole of what a drag costs per frame.
    ///
    /// The bent legs are straight, because their shape is a question for the
    /// router, and wear the short dash of one waiting for its answer. With
    /// path-following off no answer is coming, and they are drawn settled.
    private func applyTrailDraftDrag(
        _ held: TrailWaypointDrag?,
        snapping: Bool,
        on mapView: MKMapView
    ) {
        guard held != trailDraftDrag else { return }
        let released = trailDraftDrag
        trailDraftDrag = held
        // The colors come off while a point is held
        // (`MapTrailDraftShading.swift`).
        if (held == nil) != (released == nil) { refreshTrailDraftShades(on: mapView) }
        // Hidden while a point is held, and back when one is let go without a
        // rebuild (`MapTrailDraftRouteChoices.swift`).
        if held != nil {
            removeTrailDraftRouteChoices(from: mapView)
        } else if let controller = trailDraftController {
            addTrailDraftRouteChoices(
                for: trailDraftLegs,
                of: controller.draft,
                climb: trailDraftDrawn.climb,
                to: mapView
            )
        }

        if let released, released.index != held?.index,
           trailDraftCoordinates.indices.contains(released.index) {
            movePin(released.index, to: trailDraftCoordinates[released.index])
        }
        if let held {
            movePin(held.index, to: held.clCoordinate)
        }

        var bent: Set<Int> = []
        if let released { bent.formUnion(released.adjacentLegIndices) }
        if let held { bent.formUnion(held.adjacentLegIndices) }
        for legIndex in bent.sorted() {
            reshapeTrailDraftLeg(legIndex, held: held, snapping: snapping, on: mapView)
        }
    }

    /// Makes the pins on the map the pins in `facts`, in that order. Matched by
    /// waypoint id, so only a stop that has gone is taken off the map.
    private func syncTrailDraftPins(_ facts: [TrailDraftPinFacts], on mapView: MKMapView) {
        var existing = trailDraftAnnotations.keyed(by: \.waypointID, resolvingConflictsWith: { _, first, _ in first })
        var kept: [TrailDraftWaypointAnnotation] = []
        var added: [TrailDraftWaypointAnnotation] = []
        kept.reserveCapacity(facts.count)
        for fact in facts {
            if let pin = existing.removeValue(forKey: fact.waypoint.id) {
                if pin.update(from: fact) { redrawTrailDraftPin(pin, on: mapView) }
                kept.append(pin)
            } else {
                let pin = TrailDraftWaypointAnnotation(fact)
                kept.append(pin)
                added.append(pin)
            }
        }
        let gone = Array(existing.values)
        trailDraftAnnotations = kept
        if !gone.isEmpty {
            mapView.removeAnnotations(gone)
            // Removing a selected annotation takes its callout without MapKit
            // reliably reporting a deselection, as in
            // ``applyPhotoPins(_:on:)``.
            refreshOpenCallout(on: mapView)
        }
        if !added.isEmpty { mapView.addAnnotations(added) }
    }

    /// Makes the lines on the map one per leg, in leg order. A line is kept
    /// only when its leg is *equal*, state included, because a line's dash is
    /// fixed when its renderer is made.
    private func syncTrailDraftLegs(_ legs: [TrailLeg], on mapView: MKMapView) {
        var existing: [UUID: (leg: TrailLeg, line: MKPolyline)] = [:]
        for (leg, line) in zip(trailDraftLegs, trailDraftOverlays) where existing[leg.id] == nil {
            existing[leg.id] = (leg, line)
        }
        var lines: [MKPolyline] = []
        lines.reserveCapacity(legs.count)
        for leg in legs {
            if let drawn = existing[leg.id], drawn.leg == leg {
                existing[leg.id] = nil
                lines.append(drawn.line)
            } else {
                let line = Self.trailDraftLine(for: leg)
                // Beside the overlay rather than on a subclass, so the draft's
                // lines stay plain `MKPolyline`s. `rendererFor` looks the state
                // up by identity.
                trailDraftLegStyles[ObjectIdentifier(line)] = leg.snap
                addTrailDraftLegLine(line, to: mapView)
                lines.append(line)
            }
        }
        let kept = Set(lines.map { ObjectIdentifier($0) })
        let gone = trailDraftOverlays.filter { !kept.contains(ObjectIdentifier($0)) }
        if !gone.isEmpty {
            mapView.removeOverlays(gone)
            for line in gone { trailDraftLegStyles[ObjectIdentifier(line)] = nil }
        }
        trailDraftOverlays = lines
        trailDraftLegs = legs
    }

    /// Puts one pin where it should be. Ignores an index the map no longer has,
    /// because a commit can take the point away before this runs.
    private func movePin(_ index: Int, to coordinate: CLLocationCoordinate2D) {
        guard trailDraftAnnotations.indices.contains(index) else { return }
        trailDraftAnnotations[index].coordinate = coordinate
    }

    /// Redraws one leg, bent to the held point or back to its settled shape. A
    /// remove and an add, because a polyline's points cannot be changed.
    private func reshapeTrailDraftLeg(
        _ index: Int,
        held: TrailWaypointDrag?,
        snapping: Bool,
        on mapView: MKMapView
    ) {
        guard trailDraftOverlays.indices.contains(index),
              trailDraftLegs.indices.contains(index) else { return }
        let leg = trailDraftLegs[index]
        let bent = held.map { moving in
            Self.rubberBand(forLegAt: index, held: moving, between: trailDraftCoordinates)
        } ?? []
        let coordinates = bent.isEmpty
            ? leg.coordinates.map(\.clCoordinate)
            : bent
        let snap: TrailLegSnap = if bent.isEmpty {
            leg.snap
        } else {
            snapping ? .routing : .freehand
        }

        let previous = trailDraftOverlays[index]
        mapView.removeOverlay(previous)
        trailDraftLegStyles[ObjectIdentifier(previous)] = nil
        let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
        trailDraftOverlays[index] = line
        trailDraftLegStyles[ObjectIdentifier(line)] = snap
        addTrailDraftLegLine(line, to: mapView)
    }

    /// The straight line leg `index` takes while `held` is being moved, and
    /// **empty** when that leg is not one of its two. Leg *n* runs from point
    /// *n* to *n + 1*, and the last leg of a loop wraps round to the first.
    private static func rubberBand(
        forLegAt index: Int,
        held: TrailWaypointDrag,
        between points: [CLLocationCoordinate2D]
    ) -> [CLLocationCoordinate2D] {
        guard held.adjacentLegIndices.contains(index),
              points.indices.contains(index),
              points.count > 1 else { return [] }
        let next = (index + 1) % points.count
        return [
            held.index == index ? held.clCoordinate : points[index],
            held.index == next ? held.clCoordinate : points[next],
        ]
    }

    /// The polyline one leg is drawn as.
    ///
    /// **Always a line.** A drag finds its two lines by index, so a leg that
    /// gave none would shift every line after it onto the wrong leg. A shape
    /// collapsed to one coordinate falls back to the straight line between the
    /// leg's ends.
    private static func trailDraftLine(for leg: TrailLeg) -> MKPolyline {
        var coordinates = leg.coordinates.map(\.clCoordinate)
        if coordinates.count < 2 {
            coordinates = [leg.ends.startCoordinate, leg.ends.endCoordinate]
        }
        return MKPolyline(coordinates: coordinates, count: coordinates.count)
    }

    /// The renderer for any of the trail's overlays, or `nil` when this
    /// polyline is none of them.
    func trailDraftOverlayRenderer(for polyline: MKPolyline, on mapView: MKMapView) -> MKOverlayRenderer? {
        if let renderer = trailDraftRenderer(for: polyline, on: mapView) { return renderer }
        if let renderer = trailDraftPreviewRenderer(for: polyline, on: mapView) { return renderer }
        if let renderer = trailDraftAlternativeRenderer(for: polyline, on: mapView) { return renderer }
        return trailDraftShadeRenderer(for: polyline)
    }

    /// One leg's renderer, or `nil` when this polyline is not one of the
    /// draft's. `rendererFor` asks before every style that describes a hike,
    /// because a draft must not be drawn in a color and width chosen for one.
    func trailDraftRenderer(for polyline: MKPolyline, on mapView: MKMapView) -> MKPolylineRenderer? {
        guard let snap = trailDraftLegStyles[ObjectIdentifier(polyline)] else { return nil }
        let renderer = BorderedPolylineRenderer(polyline: polyline)
        // Outlined like a hike's own line, in the color that stands off this
        // map (`MapCoordinator+LineOutlines.swift`).
        outlineByTheMap(renderer, on: mapView)
        #if os(macOS)
        renderer.strokeColor = NSColor(Color.accentColor)
        #else
        renderer.strokeColor = Self.trailDraftTint(on: mapView)
        #endif
        renderer.lineWidth = Self.trailDraftLineWidth
        renderer.lineJoin = .round
        renderer.lineCap = .round
        // A solid line is `nil`: an empty `lineDashPattern` draws nothing.
        let dashes = Self.trailDraftDashes(for: snap)
        // swiftlint:disable:next legacy_objc_type
        renderer.lineDashPattern = dashes.isEmpty ? nil : dashes.map { NSNumber(value: $0) }
        return renderer
    }

    /// The dash pattern one leg's state is drawn in, empty for a solid line.
    /// See the file header.
    private static func trailDraftDashes(for snap: TrailLegSnap) -> [Int] {
        if snap.isRouting { return trailDraftRoutingDashes }
        if snap.isDegraded { return trailDraftDegradedDashes }
        return []
    }

    /// A numbered dot for one waypoint. A plain ``MKAnnotationView``, because a
    /// marker balloon points with its tip, and here the *center* sits on the
    /// line.
    func trailDraftAnnotationView(
        for annotation: TrailDraftWaypointAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView {
        let view = mapView.reusableView(
            MKAnnotationView.self,
            for: annotation,
            reuseIdentifier: TrailDraftWaypointAnnotation.reuseIdentifier
        )
        // No callout: a tap opens the place sheet
        // (`MapTrailDraftSelection.swift`).
        view.canShowCallout = false
        let diameter = Self.trailDraftPinDiameter
        view.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)

        #if canImport(UIKit)
        let layer = view.layer
        layer.backgroundColor = Self.trailDraftTint(on: mapView).cgColor
        layer.borderColor = UIColor.white.cgColor
        layer.cornerRadius = diameter / 2
        layer.borderWidth = Self.trailDraftPinBorderWidth
        layer.shadowColor = CGColor(gray: 0, alpha: 1)
        layer.shadowOpacity = Self.trailDraftPinShadowOpacity
        layer.shadowRadius = 2
        layer.shadowOffset = .zero
        furnishTrailDraftPin(view, for: annotation, on: mapView)
        // Larger while its card is up.
        view.transform = trailDraftPinTransform(for: annotation)
        #endif
        return view
    }

    /// Redraws a pin already on the map whose number or ring changed. One off
    /// screen has no view, and is drawn right when MapKit next asks for one.
    private func redrawTrailDraftPin(_ pin: TrailDraftWaypointAnnotation, on mapView: MKMapView) {
        #if canImport(UIKit)
        guard let view = mapView.view(for: pin) else { return }
        furnishTrailDraftPin(view, for: pin, on: mapView)
        #endif
    }

    #if canImport(UIKit)
    /// Writes a pin's number into it and shows or hides its ring.
    func furnishTrailDraftPin(
        _ view: MKAnnotationView,
        for annotation: TrailDraftWaypointAnnotation,
        on mapView: MKMapView
    ) {
        let diameter = Self.trailDraftPinDiameter
        let label = trailDraftNumberLabel(in: view, diameter: diameter)
        label.text = annotation.number.formatted()
        // In the color that stands off the pin as this map draws it.
        label.textColor = Self.trailDraftInk(on: mapView)
        let ring = trailDraftLoopRing(in: view, diameter: diameter)
        ring.layer.borderColor = Self.trailDraftTint(on: mapView).cgColor
        ring.isHidden = !annotation.returnsHere
    }

    /// The ring round the start of a loop. A closed loop has no second pin on
    /// its first.
    private func trailDraftLoopRing(in view: MKAnnotationView, diameter: CGFloat) -> UIView {
        let tag = 2
        if let existing = view.viewWithTag(tag) { return existing }
        let outset = Self.trailDraftLoopRingOutset
        let frame = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        let ring = UIView(frame: frame.insetBy(dx: -outset, dy: -outset))
        ring.tag = tag
        ring.isUserInteractionEnabled = false
        ring.backgroundColor = .clear
        ring.layer.cornerRadius = diameter / 2 + outset
        ring.layer.borderWidth = Self.trailDraftLoopRingWidth
        ring.isAccessibilityElement = false
        view.insertSubview(ring, at: 0)
        return ring
    }

    /// The label inside a recycled pin. Found by its tag, because a reused view
    /// already has one, and a second would draw two numbers on top of each
    /// other.
    private func trailDraftNumberLabel(in view: MKAnnotationView, diameter: CGFloat) -> UILabel {
        let tag = Self.trailDraftPinNumberTag
        if let existing = view.viewWithTag(tag) as? UILabel { return existing }
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        label.tag = tag
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        // Three digits still have to fit the dot.
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = Self.trailDraftPinDigitShrink
        // The annotation's title already says what this pin is, and VoiceOver
        // would otherwise announce the digit too.
        label.isAccessibilityElement = false
        view.addSubview(label)
        return label
    }
    #endif
}
