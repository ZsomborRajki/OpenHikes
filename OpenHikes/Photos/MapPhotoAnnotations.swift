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

    private(set) var pin: PhotoMapPin
    @objc dynamic let coordinate: CLLocationCoordinate2D
    /// Deliberately absent: the callout is the photograph, and MapKit draws it
    /// around the detail accessory alone.
    @objc let title: String? = nil
    @objc private(set) dynamic var subtitle: String?

    init(pin: PhotoMapPin) {
        self.pin = pin
        coordinate = pin.coordinate
        subtitle = Self.subtitle(of: pin)
        super.init()
    }

    /// Takes on `pin` where it is of the same photograph at the same point:
    /// another one taken there changes only how many this pin speaks for.
    /// Answers whether it did.
    func update(to pin: PhotoMapPin) -> Bool {
        guard self.pin.id == pin.id, self.pin.latitude == pin.latitude,
              self.pin.longitude == pin.longitude else { return false }
        self.pin = pin
        subtitle = Self.subtitle(of: pin)
        return true
    }

    private static func subtitle(of pin: PhotoMapPin) -> String? {
        pin.count > 1 ? String(localized: "First of \(pin.count) photos taken here") : nil
    }
}

#if os(iOS)
/// The picture inside a photo pin's callout, and the way into the gallery.
final class PhotoCalloutPreview: PhotoCalloutPreviewControl {
    /// What is on screen, so a decode that lands after the view was recycled
    /// onto another photo is dropped, and one that lands after the pin's count
    /// changed says the new one.
    private var shown: PhotoMapPin?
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
        let loads = shown?.photo.id != pin.photo.id || unavailability == .notDownloaded
        shown = pin
        if loads { unavailability = nil }
        // On every call, because a pin's count changes under a preview still
        // showing the same photo. After the line above, so a recycled view does
        // not speak the last pin's answer.
        accessibilityLabel = Self.label(for: pin, unavailable: unavailability)
        guard loads else { return }
        galleryAnchor.source = .hike(pin.photo.id)
        galleryAnchor.onPictureFound = { [weak self] in self?.draw($0) }
        showPlaceholder("photo")
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let display = await HikePhotoLoader.thumbnail(for: pin.photo, in: store)
            guard let self, let shown, shown.photo.id == pin.photo.id else { return }
            switch display {
            case .ready(let loaded):
                showPicture(loaded.image, of: .hike(pin.photo.id))
            case .unavailable(let reason):
                // The least it can say: the page a tap opens explains.
                unavailability = reason
                showPlaceholder(reason.symbolName)
                accessibilityLabel = Self.label(for: shown, unavailable: reason)
            case .loading:
                // Cancelled: the view is being recycled onto another pin, which
                // sets its own placeholder.
                break
            }
        }
    }

    /// Draws the photograph a page of the gallery has found, where this could
    /// not have it.
    private func draw(_ found: UIImage) {
        guard let shown else { return }
        unavailability = nil
        accessibilityLabel = Self.label(for: shown)
        showPicture(found, of: .hike(shown.photo.id))
    }

    override func handleTap() {
        guard let shown else { return }
        galleryAnchor.sources?.willOpen(from: galleryAnchor)
        onTap?(shown.photo.id)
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

    func applyPhotoPins(_ pins: [PhotoMapPin], on mapView: MKMapView) {
        showPins(pins, in: \.photoAnnotations, on: mapView) { annotation, pin in
            if annotation.pin == pin { return true }
            guard annotation.update(to: pin) else { return false }
            if let view = mapView.view(for: annotation) as? MKMarkerAnnotationView {
                describe(annotation, on: view)
            }
            return true
        } make: { pin in
            PhotoMapAnnotation(pin: pin)
        }
    }

    /// Opens a pin's callout for the gallery's *Show on Map*. Matched on every
    /// photo a pin stands for: the gallery shows the second one taken at a point
    /// as readily as the first.
    func applyPhotoPinSelection(
        _ selection: PinSelection?,
        on mapView: MKMapView
    ) {
        guard let selection else { return }
        let pin = photoAnnotations.first { $0.pin.photoIDs.contains(selection.photoID) }
        selectPin(pin, token: selection.token, applied: \.appliedPhotoPinSelection, on: mapView)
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
        view.accessibilityIdentifier = "photo-pin"
        applyMarkerTint(to: view)
        describe(annotation, on: view)
        return view
    }

    /// Everything a view says of its pin's photographs, which can change while
    /// the pin stays on the map.
    private func describe(_ annotation: PhotoMapAnnotation, on view: MKMarkerAnnotationView) {
        // The pin carries no title, so MapKit would speak the subtitle alone,
        // or nothing.
        view.accessibilityLabel = Self.markerLabel(for: annotation.pin)
        attachPreview(for: annotation, to: view)
    }

    private static func markerLabel(for pin: PhotoMapPin) -> String {
        let taken = HikeFormat.timestamp(pin.photo.capturedAt)
        return pin.count > 1
            ? String(localized: "\(pin.count) photos taken here, first on \(taken)")
            : String(localized: "Photo taken \(taken)")
    }

    private func applyMarkerTint(to view: MKMarkerAnnotationView) {
        #if os(macOS)
        view.markerTintColor = NSColor(drawnStyle.tint)
        #else
        view.markerTintColor = UIColor(drawnStyle.tint)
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
