//
//  MapCoordinator+WalkTimeLeft.swift
//  OpenHikes
//
//  How long the walk under way has left, in a bubble halfway along the way
//  ahead. The figure is the walk's own, ``TrailWalkSession/secondsLeft(at:)``.
//
//  Only over the walked hike's own line, because the walk outlives its screen
//  and the map may be drawing another trail. Moved and not replaced, so a fix
//  slides the bubble along the line. In the background a change is only noted,
//  and drawn once on return.
//
//  A tap on it opens the walked hike, as a tap on the line beside it does. The
//  bubble is a view, so it takes the touch from the route's own recognizer
//  (``MapView/Coordinator/isTapClaimed(at:in:)``).
//

import MapKit
import OpenHikesData
import OpenHikesShared
#if canImport(UIKit)
import UIKit
#endif

struct WalkTimeLeftMapState {
    weak var walk: TrailWalkSession?
    weak var mapView: MKMapView?
    var annotation: WalkTimeLeftAnnotation?
    /// Whether the walk moved in the background, and the bubble is owed a pass.
    var isPending = false
}

/// The time left on the walk under way, halfway along the way ahead.
final class WalkTimeLeftAnnotation: NSObject, MKAnnotation {
    static let reuseIdentifier = "walkTimeLeft"

    /// `dynamic`, so MapKit hears the move through key-value observing and takes
    /// the view with it.
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var seconds: TimeInterval

    @objc var title: String? { String(localized: "\(HikeFormat.travelTime(seconds)) left") }
    @objc let subtitle: String? = nil

    init(_ mark: WalkTimeLeftMark) {
        coordinate = mark.coordinate
        seconds = mark.seconds
    }

    var spokenDescription: String {
        String(localized: "\(HikeFormat.spokenTravelTime(seconds)) left")
    }
}

#if os(iOS)
final class WalkTimeLeftView: TravelTimeBubbleView {
    func show(_ annotation: WalkTimeLeftAnnotation) {
        self.annotation = annotation
        // The asset and not `Color.accentColor`, which is grayed behind a sheet: see
        // ``MapView/Coordinator/trailDraftTint(on:)``.
        showTime(annotation.title, fill: MapView.Coordinator.accentAsset)
        // Never gives way: MapKit settles a collision by hiding the lower priority,
        // and a place's pin would take the walk's one figure off the map.
        displayPriority = .required
        accessibilityLabel = annotation.spokenDescription
        // It opens the walked hike.
        accessibilityTraits = .button
        accessibilityIdentifier = "walk-time-left"
    }
}
#endif

extension MapView.Coordinator {
    func observeWalkTimeLeft(_ walk: TrailWalkSession, on mapView: MKMapView) {
        walkTimeLeft.walk = walk
        walkTimeLeft.mapView = mapView
        applyWalkTimeLeft(on: mapView)
        reobserving(self, mapView, walk) {
            _ = walk.walkedHikeID
            _ = walk.phase
            _ = walk.metersLeft
        } onChange: { coordinator, map, model in
            coordinator.observeWalkTimeLeft(model, on: map)
        }
    }

    /// Puts the bubble where the walk now says, moves it there, or takes it away.
    /// In the background, notes that it is owed a pass. Asked when the walk moves,
    /// and when the route under it changes.
    func applyWalkTimeLeft(on mapView: MKMapView) {
        guard isForeground else {
            walkTimeLeft.isPending = true
            return
        }
        walkTimeLeft.isPending = false
        let mark = walkTimeLeft.walk?.timeLeftMark().flatMap { $0.hikeID == routeID ? $0 : nil }
        guard let mark else {
            if let drawn = walkTimeLeft.annotation {
                mapView.removeAnnotation(drawn)
                walkTimeLeft.annotation = nil
            }
            return
        }
        guard let drawn = walkTimeLeft.annotation else {
            let annotation = WalkTimeLeftAnnotation(mark)
            walkTimeLeft.annotation = annotation
            mapView.addAnnotation(annotation)
            return
        }
        drawn.coordinate = mark.coordinate
        drawn.seconds = mark.seconds
        #if os(iOS)
        // A view MapKit has not made yet takes the figure when it is asked for.
        (mapView.view(for: drawn) as? WalkTimeLeftView)?.show(drawn)
        #endif
    }

    /// A tap on the bubble. Answers whether the tap was on it.
    func selectWalkTimeLeft(_ view: MKAnnotationView, on mapView: MKMapView) -> Bool {
        guard let timeLeft = view.annotation as? WalkTimeLeftAnnotation else { return false }
        // Let go of, so a second tap is heard after Back.
        mapView.deselectAnnotation(timeLeft, animated: false)
        HapticMoment.targetHit.play()
        drawnRouteTap?.open()
        return true
    }

    /// The pass the bubble is owed for a walk that moved in the background.
    func applyPendingWalkTimeLeft() {
        guard walkTimeLeft.isPending, let mapView = walkTimeLeft.mapView else { return }
        applyWalkTimeLeft(on: mapView)
    }

    /// The bubble's view, or `nil` for an annotation that is not the walk's.
    func walkTimeLeftView(for annotation: any MKAnnotation, on mapView: MKMapView) -> MKAnnotationView? {
        guard let timeLeft = annotation as? WalkTimeLeftAnnotation else { return nil }
        #if os(iOS)
        let view = mapView.reusableView(
            WalkTimeLeftView.self,
            for: timeLeft,
            reuseIdentifier: WalkTimeLeftAnnotation.reuseIdentifier
        )
        view.show(timeLeft)
        return view
        #else
        return mapView.reusableView(
            MKAnnotationView.self,
            for: timeLeft,
            reuseIdentifier: WalkTimeLeftAnnotation.reuseIdentifier
        )
        #endif
    }
}
