//
//  MapCommunityCommonsPhotos.swift
//  OpenHikes
//
//  The Wikimedia Commons photographs the *Community* tab found, on the map as
//  thumbnails that give way to the hike markers. See ``CommunityCommonsPhotos``
//  and ``CommonsPhotoPinView``. A tap opens the photograph's own screen,
//  ``CommonsPhotoView``.
//
//  Photographs too close together to draw apart are drawn as one, the newest
//  with a count in its corner, and a tap opens them as a grid
//  (``CommonsPhotoGroupView``). MapKit does the grouping
//  (`clusteringIdentifier`), so a group comes apart as the map zooms in. The
//  maker's are never grouped: there, a photograph is one spot to put a stop on.
//

import MapKit
import OpenHikesData
import OpenHikesShared

/// One of the tab's photographs on the map. Its own class, because a tap finds
/// the maker's by class and must not open the maker's card for one of these.
final class CommunityCommonsPhotoAnnotation: CommonsPhotoAnnotation {
    static let reuseIdentifier = "communityCommonsPhoto"
    /// What MapKit groups overlapping thumbnails by.
    static let clusteringIdentifier = "communityCommonsPhotos"
    /// The view a group is drawn with: the same thumbnail, with a count.
    static let groupReuseIdentifier = "communityCommonsPhotoGroup"

    /// The photographs a group MapKit made of these stands for, newest first:
    /// the first is the one drawn. The Commons page settles a tie, so the same
    /// group always draws the same picture.
    static func photos(in group: MKClusterAnnotation) -> [CommonsPhoto] {
        group.memberAnnotations
            .compactMap { ($0 as? Self)?.photo }
            .sorted { lhs, rhs in
                guard lhs.pin.capturedAt == rhs.pin.capturedAt else { return lhs.pin.capturedAt > rhs.pin.capturedAt }
                return lhs.credit.license.sourceURL.absoluteString < rhs.credit.license.sourceURL.absoluteString
            }
    }
}

extension MapView.Coordinator {
    func applyCommunityCommonsPhotos(_ photos: [CommonsPhoto], on mapView: MKMapView) {
        showPins(photos, in: \.communityCommonsPhotoAnnotations, on: mapView) { pin, photo in
            pin.update(to: photo)
        } make: { photo in
            CommunityCommonsPhotoAnnotation(photo: photo)
        }
    }

    /// The view for one of the maker's annotations, a community photograph or a
    /// group of them, or `nil` for any other.
    func ownedAnnotationView(for annotation: any MKAnnotation, on mapView: MKMapView) -> MKAnnotationView? {
        if let maker = makerAnnotationView(for: annotation, on: mapView) { return maker }
        // *Edit Route*'s two handles — see `MapRouteTrim.swift`.
        if let handle = routeTrimHandleView(for: annotation, on: mapView) { return handle }
        if let group = annotation as? MKClusterAnnotation {
            return communityCommonsPhotoGroupView(for: group, on: mapView)
        }
        guard let photo = annotation as? CommunityCommonsPhotoAnnotation else { return nil }
        #if os(iOS)
        let view = mapView.reusableView(
            CommonsPhotoPinView.self,
            for: photo,
            reuseIdentifier: CommunityCommonsPhotoAnnotation.reuseIdentifier
        )
        view.show(photo.photo)
        view.clusteringIdentifier = CommunityCommonsPhotoAnnotation.clusteringIdentifier
        view.accessibilityIdentifier = "community-commons-photo-pin"
        view.accessibilityHint = String(localized: "Opens the photo")
        return view
        #else
        return mapView.reusableView(
            MKAnnotationView.self,
            for: photo,
            reuseIdentifier: CommunityCommonsPhotoAnnotation.reuseIdentifier
        )
        #endif
    }

    /// A group of the tab's photographs, or `nil` for a group of anything else.
    /// Only these views have a `clusteringIdentifier`.
    private func communityCommonsPhotoGroupView(
        for group: MKClusterAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView? {
        let photos = CommunityCommonsPhotoAnnotation.photos(in: group)
        guard let newest = photos.first else { return nil }
        #if os(iOS)
        let view = mapView.reusableView(
            CommonsPhotoPinView.self,
            for: group,
            reuseIdentifier: CommunityCommonsPhotoAnnotation.groupReuseIdentifier
        )
        view.show(newest, standingFor: photos.count)
        view.accessibilityIdentifier = "community-commons-photo-group"
        view.accessibilityHint = String(localized: "Opens the photos")
        return view
        #else
        return mapView.reusableView(
            MKAnnotationView.self,
            for: group,
            reuseIdentifier: CommunityCommonsPhotoAnnotation.groupReuseIdentifier
        )
        #endif
    }

    /// Opens the screen of a pin that has one: the maker's own, a saved hike's
    /// places, a community photograph or a group of them, and the walk's time
    /// left. Answers whether it was one of them.
    func selectOwnedAnnotation(_ view: MKAnnotationView, on mapView: MKMapView) -> Bool {
        selectTrailDraftAnnotation(view, on: mapView)
            || selectHikePlaceAnnotation(view, on: mapView)
            || selectCommunityCommonsPhoto(view, on: mapView)
            || selectCommunityCommonsPhotoGroup(view, on: mapView)
            || selectWalkTimeLeft(view, on: mapView)
    }

    /// Opens a community photograph's screen. Answers whether the tap was on
    /// one.
    private func selectCommunityCommonsPhoto(_ view: MKAnnotationView, on mapView: MKMapView) -> Bool {
        guard let annotation = view.annotation as? CommunityCommonsPhotoAnnotation else { return false }
        // Let go of, so that a second tap on the same picture is heard after
        // Back.
        mapView.deselectAnnotation(annotation, animated: false)
        HapticMoment.targetHit.play()
        community?.open(annotation.photo)
        return true
    }

    /// Opens a group's grid. Answers whether the tap was on one.
    private func selectCommunityCommonsPhotoGroup(_ view: MKAnnotationView, on mapView: MKMapView) -> Bool {
        guard let group = view.annotation as? MKClusterAnnotation else { return false }
        let photos = CommunityCommonsPhotoAnnotation.photos(in: group)
        guard !photos.isEmpty else { return false }
        mapView.deselectAnnotation(group, animated: false)
        HapticMoment.targetHit.play()
        community?.open(photos)
        return true
    }
}
