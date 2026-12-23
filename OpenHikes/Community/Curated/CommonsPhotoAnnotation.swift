//
//  CommonsPhotoAnnotation.swift
//  OpenHikes
//
//  A Wikimedia Commons photograph on the map, for the *Community* tab
//  (`MapCommunityCommonsPhotos.swift`) and the trail maker
//  (`MapTrailDraftPhotos.swift`). Each draws a subclass of its own, because the
//  map tells the two apart by class: a community photograph is grouped and
//  opens its own screen, and the maker's opens the maker's card.
//

import MapKit

/// One photograph, in the shape MapKit wants it. Never drawn as itself.
class CommonsPhotoAnnotation: NSObject, MKAnnotation {
    let photo: CommonsPhoto
    @objc dynamic let coordinate: CLLocationCoordinate2D
    /// Both keys, because MapKit reads them by key-value coding once a second
    /// annotation is up: see `MapAnnotationKeyCodingTests`.
    @objc let title: String? = nil
    @objc let subtitle: String? = nil

    /// `nil` for a photograph with no place to stand on the map.
    required init?(photo: CommonsPhoto) {
        guard let camera = photo.pin.coordinate else { return nil }
        self.photo = photo
        coordinate = camera
        super.init()
    }
}

extension MapView.Coordinator {
    /// Puts one surface's photographs on the map in place of the last answer's,
    /// and does nothing when they are the same, or an unrelated pass would
    /// re-drop every one.
    ///
    /// What is drawn is read back off the map, in no particular order, so the
    /// two are compared as sets. Only `Pin`'s own are taken down, which leaves
    /// the other surface's where they are.
    func applyCommonsPhotos<Pin: CommonsPhotoAnnotation>(
        _ photos: [CommonsPhoto],
        as pin: Pin.Type,
        on mapView: MKMapView
    ) {
        let drawn = mapView.annotations.compactMap { $0 as? Pin }
        guard drawn.count != photos.count || Set(drawn.map(\.photo)) != Set(photos) else { return }
        if !drawn.isEmpty {
            mapView.removeAnnotations(drawn)
        }
        guard !photos.isEmpty else { return }
        mapView.addAnnotations(photos.compactMap { pin.init(photo: $0) })
    }
}
