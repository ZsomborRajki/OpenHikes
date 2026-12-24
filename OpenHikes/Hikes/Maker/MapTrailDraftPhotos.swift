//
//  MapTrailDraftPhotos.swift
//  OpenHikes
//
//  The Wikimedia Commons photographs *Search this area* found, on the maker's
//  map (``TrailDraftPhotos``). Each is a thumbnail that gives way to the
//  drawing's own stops and places (``CommonsPhotoPinView``): a hidden
//  photograph is a zoom away, and a hidden stop could not be dragged.
//
//  A tap opens the maker's place card on it
//  (``TrailDraftSelection/photo(_:)``), never a callout.
//

import MapKit
#if canImport(UIKit)
import UIKit
#endif

/// One of the maker's photographs on the map: see ``CommonsPhotoAnnotation``.
final class TrailDraftPhotoAnnotation: CommonsPhotoAnnotation {
    static let reuseIdentifier = "trailDraftPhoto"
}

extension MapView.Coordinator {
    func applyTrailDraftPhotos(_ photos: [CommonsPhoto], on mapView: MKMapView) {
        showPins(photos, in: \.trailDraftPhotoAnnotations, on: mapView) { pin, photo in
            pin.photo == photo
        } make: { photo in
            TrailDraftPhotoAnnotation(photo: photo)
        }
    }

    func trailDraftPhotoView(for annotation: TrailDraftPhotoAnnotation, on mapView: MKMapView) -> MKAnnotationView {
        #if os(iOS)
        let view = mapView.reusableView(
            CommonsPhotoPinView.self,
            for: annotation,
            reuseIdentifier: TrailDraftPhotoAnnotation.reuseIdentifier
        )
        view.show(annotation.photo)
        view.accessibilityIdentifier = "trail-draft-photo-pin"
        return view
        #else
        return mapView.reusableView(
            MKAnnotationView.self,
            for: annotation,
            reuseIdentifier: TrailDraftPhotoAnnotation.reuseIdentifier
        )
        #endif
    }
}
