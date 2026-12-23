//
//  MapPhotoAnnotations.swift
//  OpenHikes
//
//  The photo pins: a marker on the trail where a picture was taken, and the
//  picture inside its callout.
//
//  The preview is a control with an action of its own, because MapKit
//  documents `calloutAccessoryControlTapped(_:)` for the left and right
//  accessories, and this is the detail one.
//

import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

final class PhotoMapAnnotation: NSObject, MKAnnotation {
    static let reuseIdentifier = "photoMapPin"

    let pin: PhotoMapPin
    @objc dynamic let coordinate: CLLocationCoordinate2D
    /// Deliberately absent: the callout is the photograph, and MapKit draws it
    /// around the detail accessory alone.
    @objc let title: String? = nil
    @objc let subtitle: String?

    init(pin: PhotoMapPin) {
        self.pin = pin
        coordinate = pin.coordinate
        subtitle = pin.count > 1
            ? String(localized: "First of \(pin.count) photos taken here")
            : nil
        super.init()
    }
}

#if os(iOS)
/// The picture inside a photo pin's callout, and the way into the gallery.
final class PhotoCalloutPreview: PhotoCalloutPreviewControl {
    /// The photo on screen, so a decode that lands after the view was recycled
    /// onto another pin is dropped.
    private var photoID: UUID?
    /// What the last finished load found, or `nil` while one is in flight and
    /// for a photo that drew. Kept for a reselect of the same pin, which does
    /// not load again and has to be described the same.
    private var unavailability: PhotoUnavailability?
    private var loadTask: Task<Void, Never>?
    private var onTap: ((UUID) -> Void)?

    init() {
        super.init(accessibilityIdentifier: "photo-pin-preview")
    }

    /// Points the preview at a pin. MapKit asks again on every reselect, and
    /// decoding the same photo again would flash it.
    func show(
        _ pin: PhotoMapPin,
        store: HikePhotoStore,
        onTap: @escaping (UUID) -> Void
    ) {
        self.onTap = onTap
        // A Commons copy that could not be downloaded is asked for again: the
        // connection may be back, and there is no picture to flash.
        let loads = photoID != pin.photo.id || unavailability == .notDownloaded
        if loads { unavailability = nil }
        // On every call, because a pin's count changes under a preview still
        // showing the same photo. After the line above, so a recycled view does
        // not speak the last pin's answer.
        accessibilityLabel = Self.label(for: pin, unavailable: unavailability)
        guard loads else { return }
        photoID = pin.photo.id
        showPlaceholder("photo")
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let display = await HikePhotoLoader.thumbnail(for: pin.photo, in: store)
            guard let self, photoID == pin.photo.id else { return }
            switch display {
            case .ready(let loaded):
                showPicture(loaded.image, of: .hike(pin.photo.id))
            case .unavailable(let reason):
                // The least it can say: the page a tap opens explains.
                unavailability = reason
                showPlaceholder(reason.symbolName)
                accessibilityLabel = Self.label(for: pin, unavailable: reason)
            case .loading:
                // Cancelled: the view is being recycled onto another pin, which
                // sets its own placeholder.
                break
            }
        }
    }

    override func handleTap() {
        guard let photoID else { return }
        galleryAnchor.sources?.willOpen(from: galleryAnchor)
        onTap?(photoID)
    }

    /// VoiceOver cannot describe a photograph, so it says when it was taken.
    private static func label(for pin: PhotoMapPin) -> String {
        let taken = HikeFormat.timestamp(pin.photo.capturedAt)
        return pin.count > 1
            ? String(localized: "Open photo taken \(taken), first of \(pin.count) taken here")
            : String(localized: "Open photo taken \(taken)")
    }

    /// The same, with why there is no picture. Still "open", because the page a
    /// tap opens is where that is explained.
    private static func label(
        for pin: PhotoMapPin,
        unavailable reason: PhotoUnavailability?
    ) -> String {
        let name = label(for: pin)
        return reason?.spoken(after: name) ?? name
    }
}
#endif

// MARK: - Photo pins on the map

extension MapView.Coordinator {
    /// Applies the pins a screen has published imperatively, so that taking a
    /// photo evaluates no SwiftUI view.
    func observePhotoPins(_ controller: PhotoMapPinController, on mapView: MKMapView) {
        photoPinController = controller
        applyPhotoPins(controller.pins, on: mapView)
        // After the pins, always: the selection looks for one of them.
        applyPhotoPinSelection(controller.selection, on: mapView)
        reobserving(self, mapView, controller) {
            _ = controller.pins
            _ = controller.selection
        } onChange: { coordinator, map, model in
            coordinator.observePhotoPins(model, on: map)
        }
    }

    /// Rebuilds the pins whole: a gallery is small, and this runs when a photo
    /// is taken, imported or deleted. The guard keeps a republish of the same
    /// list from dropping every marker again.
    func applyPhotoPins(_ pins: [PhotoMapPin], on mapView: MKMapView) {
        guard photoAnnotations.map(\.pin) != pins else { return }
        if !photoAnnotations.isEmpty {
            mapView.removeAnnotations(photoAnnotations)
            photoAnnotations = []
            // One may have been the open callout: ``refreshOpenCallout(on:)``.
            refreshOpenCallout(on: mapView)
        }
        guard !pins.isEmpty else { return }
        let annotations = pins.map(PhotoMapAnnotation.init)
        photoAnnotations = annotations
        mapView.addAnnotations(annotations)
    }

    /// Opens a pin's callout for the gallery's *Show on Map*.
    ///
    /// A request for a pin that is not on the map is kept, its token not yet
    /// recorded, because this runs again when the pins are republished. Matched
    /// on every photo a pin stands for: the gallery shows the second one taken
    /// at a point as readily as the first.
    func applyPhotoPinSelection(
        _ selection: PinSelection?,
        on mapView: MKMapView
    ) {
        guard let selection, appliedPhotoPinSelection != selection.token else { return }
        guard let annotation = photoAnnotations.first(
            where: { $0.pin.photoIDs.contains(selection.photoID) }
        ) else { return }
        appliedPhotoPinSelection = selection.token
        mapView.selectAnnotation(annotation, animated: true)
    }

    /// Recolors the markers in place when the route's tint moves, because
    /// removing one would close a callout the hiker may have open.
    func refreshPhotoPinColor(on mapView: MKMapView) {
        for annotation in photoAnnotations {
            guard let view = mapView.view(for: annotation) as? MKMarkerAnnotationView else { continue }
            applyMarkerTint(to: view)
        }
    }

    func photoAnnotationView(
        for annotation: PhotoMapAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView {
        let view = mapView.reusableView(
            MKMarkerAnnotationView.self,
            for: annotation,
            reuseIdentifier: PhotoMapAnnotation.reuseIdentifier
        )
        view.canShowCallout = true
        view.glyphImage = Self.photoPinGlyph
        // MapKit would hide a pin to declutter, and *Show on Map* would then
        // show an empty map.
        view.displayPriority = .required
        // The pin carries no title, so MapKit would speak the subtitle alone,
        // or nothing.
        view.accessibilityLabel = Self.markerLabel(for: annotation.pin)
        view.accessibilityIdentifier = "photo-pin"
        applyMarkerTint(to: view)
        attachPreview(for: annotation, to: view)
        return view
    }

    private static func markerLabel(for pin: PhotoMapPin) -> String {
        let taken = HikeFormat.timestamp(pin.photo.capturedAt)
        return pin.count > 1
            ? String(localized: "\(pin.count) photos taken here, first on \(taken)")
            : String(localized: "Photo taken \(taken)")
    }

    private func applyMarkerTint(to view: MKMarkerAnnotationView) {
        #if os(macOS)
        view.markerTintColor = NSColor(routeTint)
        #else
        view.markerTintColor = UIColor(routeTint)
        #endif
    }

    private func attachPreview(
        for annotation: PhotoMapAnnotation,
        to view: MKMarkerAnnotationView
    ) {
        #if os(iOS)
        let preview = view.detailCalloutAccessoryView as? PhotoCalloutPreview
            ?? PhotoCalloutPreview()
        view.detailCalloutAccessoryView = preview
        let store = photoPinController?.store ?? .shared
        preview.galleryAnchor.sources = photoPinController?.gallerySources
        // Left open under the gallery, which flies the photograph back into it.
        preview.show(annotation.pin, store: store) { [weak self] photoID in
            self?.photoPinController?.open(photoID)
        }
        #endif
    }

    /// A camera and not the picture, which would be a smudge at about 20pt.
    private static var photoPinGlyph: PhotoImage? {
        #if os(iOS)
        UIImage(systemName: "camera.fill")
        #else
        nil
        #endif
    }
}
