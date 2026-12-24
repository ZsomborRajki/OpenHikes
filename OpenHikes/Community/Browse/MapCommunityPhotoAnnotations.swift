//
//  MapCommunityPhotoAnnotations.swift
//  OpenHikes
//
//  Where the photographs of the hike being previewed were taken, as pins that
//  open the picture.
//
//  Only ever the open preview's. A photograph's place is in the submission's
//  pins asset, which only the screen that opened the hike downloads. See
//  ``CommunityMapPreview/closed(_:)``.
//
//  Never decluttered, unlike the hike markers: this map is the only place that
//  says where a picture was taken, and two taken a few meters apart are
//  ordinary.
//
//  Not a ``PhotoMapAnnotation``, which holds a ``HikePhoto`` of the hiker's own
//  store. These files are somebody else's, and go with the visit.
//

import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One photograph of the previewed hike, in the shape MapKit wants it.
final class CommunityPhotoMapAnnotation: NSObject, MKAnnotation {
    static let reuseIdentifier = "communityPhotoPin"

    /// The photograph this pin stands for. Replaced when the same file moves to
    /// another place in the gallery, and never by another file. See
    /// ``MapView/Coordinator/applyCommunityPhotoPins(_:on:)``, the only writer.
    var photo: CommunityPreviewPhoto
    @objc dynamic let coordinate: CLLocationCoordinate2D
    /// Deliberately absent: the callout is the photograph.
    @objc let title: String? = nil
    /// When it was taken, the one fact this app has about it.
    @objc let subtitle: String?

    init(photo: CommunityPreviewPhoto) {
        self.photo = photo
        coordinate = photo.coordinate
        subtitle = HikeFormat.timestamp(photo.capturedAt)
        super.init()
    }
}

#if os(iOS)
/// The picture inside a community photo pin's callout, and the way into the
/// gallery at that photograph.
final class CommunityPhotoCalloutPreview: PhotoCalloutPreviewControl {
    /// Which photograph is on screen, so that a decode that lands after the
    /// view was reused for another pin is dropped.
    ///
    /// Told apart by its file, never by its ``CommunityPreviewPhoto/index``:
    /// these views are reused across previews, where pin 0 of the next hike
    /// would keep the last hike's picture. An index also moves when
    /// contributions land ahead of it.
    private var shown: CommunityPreviewPhoto?
    private var loadTask: Task<Void, Never>?
    private var onTap: ((URL) -> Void)?

    init() {
        super.init(accessibilityIdentifier: "community-photo-pin-preview")
    }

    /// Points the preview at a photograph. MapKit asks again on every reselect,
    /// and decoding the same one again would flash it.
    func show(_ photo: CommunityPreviewPhoto, onTap: @escaping (URL) -> Void) {
        self.onTap = onTap
        accessibilityLabel = Self.label(for: photo)
        let isShowing = shown?.fileURL == photo.fileURL
        shown = photo
        guard !isShowing else { return }
        showPlaceholder("photo")
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            // The strip's own decode, at this box's size.
            let decoded = await CommunityPhotoTile.decode(
                photo.fileURL,
                maxPixelSize: Int(Self.previewWidth * 3)
            )
            guard let self, shown?.fileURL == photo.fileURL else { return }
            guard let decoded else {
                // Usually the visit has ended and its files are gone. There is
                // nothing to do about it from a callout.
                showPlaceholder("exclamationmark.triangle")
                return
            }
            showPicture(decoded, of: .file(photo.fileURL))
        }
    }

    override func handleTap() {
        guard let shown else { return }
        galleryAnchor.sources?.willOpen(from: galleryAnchor)
        onTap?(shown.fileURL)
    }

    /// VoiceOver cannot describe a photograph, so it says when it was taken.
    private static func label(for photo: CommunityPreviewPhoto) -> String {
        String(localized: "Photo taken \(HikeFormat.timestamp(photo.capturedAt))")
    }
}
#endif

// MARK: - The previewed hike's photo pins

extension MapView.Coordinator {
    /// Observes the pins the open preview has published and applies them
    /// imperatively, with no SwiftUI view evaluated.
    func observeCommunityPhotoPins(_ preview: CommunityMapPreview, on mapView: MKMapView) {
        applyCommunityPhotoPins(preview.photoPins, on: mapView)
        // After the pins, always: the selection looks for one of them.
        applyCommunityPhotoPinSelection(preview.photoPinSelection, on: mapView)
        reobserving(self, mapView, preview) {
            _ = preview.photoPins
            _ = preview.photoPinSelection
        } onChange: { coordinator, map, model in
            coordinator.observeCommunityPhotoPins(model, on: map)
        }
    }

    /// Puts up the pins for `photos`, matched to the ones standing by file,
    /// because a photograph's place in the gallery moves when contributions
    /// land ahead of it.
    ///
    /// A pin whose file is still wanted, where it stood, stays up with its
    /// place updated, and so does a callout the hiker opened on it.
    func applyCommunityPhotoPins(_ photos: [CommunityPreviewPhoto], on mapView: MKMapView) {
        guard communityPhotoAnnotations.map(\.photo) != photos else { return }
        var standing = Dictionary(communityPhotoAnnotations.map { ($0.photo.fileURL, $0) }) { first, _ in first }
        var moved: [CommunityPhotoMapAnnotation] = []
        var joined: [CommunityPhotoMapAnnotation] = []
        let wanted = photos.map { photo in
            if let pin = standing.removeValue(forKey: photo.fileURL) {
                if pin.photo.latitude == photo.latitude, pin.photo.longitude == photo.longitude {
                    pin.photo = photo
                    return pin
                }
                // The same file taken somewhere else is another pin.
                moved.append(pin)
            }
            let pin = CommunityPhotoMapAnnotation(photo: photo)
            joined.append(pin)
            return pin
        }
        let gone = Array(standing.values) + moved
        communityPhotoAnnotations = wanted
        if !gone.isEmpty {
            mapView.removeAnnotations(gone)
            // One of them may have been the open callout — see
            // ``refreshOpenCallout(on:)``.
            refreshOpenCallout(on: mapView)
        }
        if !joined.isEmpty {
            mapView.addAnnotations(joined)
        }
    }

    /// Opens a pin's callout because the gallery asked for it.
    func applyCommunityPhotoPinSelection(
        _ selection: CommunityPhotoPinSelection?,
        on mapView: MKMapView
    ) {
        guard let selection else { return }
        let pin = communityPhotoAnnotations.first { $0.photo.fileURL == selection.file }
        selectPin(pin, token: selection.token, applied: \.appliedCommunityPhotoPinSelection, on: mapView)
    }

    /// A camera in a marker, with the photograph in the callout it opens.
    func communityPhotoAnnotationView(
        for annotation: CommunityPhotoMapAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView {
        let view = mapView.reusableView(
            MKMarkerAnnotationView.self,
            for: annotation,
            reuseIdentifier: CommunityPhotoMapAnnotation.reuseIdentifier
        )
        view.canShowCallout = true
        // So that a pin that joins while the hiker is looking shows it is new.
        view.animatesWhenAdded = true
        #if os(iOS)
        view.glyphImage = UIImage(systemName: "camera.fill")
        // Not `.tintColor`, which a sheet over the map grays, nor MapKit's white
        // glyph: see ``MapView/Coordinator/trailDraftTint(on:)`` and
        // ``MapView/Coordinator/trailDraftInk(on:)``.
        view.markerTintColor = Self.accentAsset
        view.glyphTintColor = .systemBackground
        let preview = view.detailCalloutAccessoryView as? CommunityPhotoCalloutPreview
            ?? CommunityPhotoCalloutPreview()
        preview.galleryAnchor.sources = community?.preview.gallerySources
        // Left open under the gallery, like the hiker's own pins.
        preview.show(annotation.photo) { [weak self] file in
            self?.community?.preview.openPhoto(file)
        }
        view.detailCalloutAccessoryView = preview
        #endif
        // Never hidden by a neighbor. See this file's header.
        view.displayPriority = .required
        // The pin has no title, and MapKit would speak the time alone, which
        // does not say whose walk the picture is of.
        view.accessibilityLabel = String(
            localized: "Community hike photo, taken \(HikeFormat.timestamp(annotation.photo.capturedAt))"
        )
        view.accessibilityIdentifier = "community-photo-pin"
        return view
    }
}
