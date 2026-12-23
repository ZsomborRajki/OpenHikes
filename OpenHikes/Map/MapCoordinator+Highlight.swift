//
//  MapCoordinator+Highlight.swift
//  OpenHikes
//
//  The selection dot: one annotation that follows an elevation-chart scrub or
//  an auto-follow match, added, moved and removed straight on `MKMapView`. Its
//  view is an open community preview's dot too, on that hike's line: see
//  `MapCommunityPreviewHighlight.swift`.
//

import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    /// A small filled dot in `tint` with a white ring.
    ///
    /// Each kind has a reuse identifier of its own, so what a caller sets on the
    /// view beyond this never turns up on a recycled view of the other.
    func highlightDotView(
        for annotation: any MKAnnotation,
        tint: Color,
        reuseIdentifier: String,
        on mapView: MKMapView
    ) -> MKAnnotationView {
        let view = mapView.reusableView(MKAnnotationView.self, for: annotation, reuseIdentifier: reuseIdentifier)
        view.canShowCallout = false

        let diameter: CGFloat = 18
        view.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        #if os(macOS)
        view.wantsLayer = true
        let layer = view.layer ?? CALayer()
        view.layer = layer
        layer.backgroundColor = NSColor(tint).withAlphaComponent(1).cgColor
        layer.borderColor = NSColor.white.cgColor
        #else
        let layer = view.layer
        layer.backgroundColor = UIColor(tint).withAlphaComponent(1).cgColor
        layer.borderColor = UIColor.white.cgColor
        #endif
        layer.cornerRadius = diameter / 2
        layer.borderWidth = 3
        let annotationShadowOpacity: Float = 0.3
        layer.shadowColor = CGColor(gray: 0, alpha: 1)
        layer.shadowOpacity = annotationShadowOpacity
        layer.shadowRadius = 2
        layer.shadowOffset = .zero
        // Faded here as well as on every move, for two views the move never
        // reaches: a new dot's, which MapKit has not made yet, and a recycled
        // one, which comes back at the alpha it was left at.
        setAlpha(highlightAlpha(at: annotation.coordinate, on: mapView), on: view)
        return view
    }

    /// Rebuilds the annotation so `viewFor` recreates its dot in the new tint.
    func refreshHighlightColor(on mapView: MKMapView) {
        guard let annotation = highlightAnnotation else { return }
        mapView.removeAnnotation(annotation)
        mapView.addAnnotation(annotation)
    }

    /// Adds, moves or removes the single highlight annotation.
    func applyHighlight(_ coordinate: CLLocationCoordinate2D?, on mapView: MKMapView) {
        guard let coordinate else {
            if let annotation = highlightAnnotation {
                mapView.removeAnnotation(annotation)
                highlightAnnotation = nil
            }
            return
        }
        if let annotation = highlightAnnotation {
            if annotation.coordinate.latitude != coordinate.latitude
                || annotation.coordinate.longitude != coordinate.longitude {
                annotation.coordinate = coordinate
            }
        } else {
            let annotation = MKPointAnnotation()
            annotation.coordinate = coordinate
            highlightAnnotation = annotation
            mapView.addAnnotation(annotation)
        }
        updateHighlightOpacity(on: mapView)
    }

    /// Fades both dots where one coincides with the "my location" puck, so the
    /// hiker's real position stays the one that reads clearly. `zPriority` does not
    /// help: `MKUserLocationView` isn't ordered against custom annotations.
    func updateHighlightOpacity(on mapView: MKMapView) {
        updateOpacity(of: highlightAnnotation, on: mapView)
        updateOpacity(of: communityPreviewHighlight, on: mapView)
    }

    private func updateOpacity(of annotation: (any MKAnnotation)?, on mapView: MKMapView) {
        guard let annotation,
              let view = mapView.view(for: annotation) else { return }
        setAlpha(highlightAlpha(at: annotation.coordinate, on: mapView), on: view)
    }

    private func highlightAlpha(at coordinate: CLLocationCoordinate2D, on mapView: MKMapView) -> CGFloat {
        guard let userCoordinate = mapView.userLocation.location?.coordinate else { return 1 }
        let selectionPoint = mapView.convert(coordinate, toPointTo: mapView)
        let userPoint = mapView.convert(userCoordinate, toPointTo: mapView)
        let distance = hypot(selectionPoint.x - userPoint.x, selectionPoint.y - userPoint.y)
        return distance < Self.overlapThresholdPoints ? Self.overlapFadedAlpha : 1
    }

    func setAlpha(_ alpha: CGFloat, on view: MKAnnotationView) {
        #if os(macOS)
        view.alphaValue = alpha
        #else
        view.alpha = alpha
        #endif
    }
}
