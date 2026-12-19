//
//  MapTrailDraftPreview.swift
//  OpenHikes
//
//  What the card on the maker's map is about, drawn on the map: the stop it
//  is on, larger, and the line its button would add, dashed.
//
//  ## Said before it is done
//
//  *Add Stop* used to be a button whose effect a hiker found out by pressing
//  it: the stop went into whichever leg ran nearest, which on a loop was
//  rarely the one they meant. The rule is simpler now — see
//  `TrailStopPlacement.swift` — and it is also shown. While a card that can
//  add to the route is up, the map draws the leg the stop would add, from
//  the point it would follow through the spot to the point it would come
//  before; for *Close Loop*, the way back to the start. Straight and in the
//  short dash a leg waiting for its route wears, because that is what it is:
//  a line that does not exist yet, whose shape the router has not been asked
//  for.
//
//  ## The stop the card is on
//
//  Apple Maps enlarges the marker whose card is open. The maker's pins are
//  deselected the moment MapKit selects them — see
//  `MapTrailDraftSelection.swift` — so there is no selection of MapKit's to
//  draw, and the pin is scaled from ``TrailDraftController/selection``
//  instead. Its row is tinted off the same value, so the card, the pin and
//  the row read as one thing.
//
//  Both are applied from the draft's one observation pass, like everything
//  else the maker draws, and each is compared with what is already on the
//  map first: a tap that changes neither costs nothing.
//

import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// What the map has drawn for the card that is up.
struct TrailDraftPreviewLayer {
    /// The stop whose card is up, or `nil`.
    var selectedStop: UUID?
    /// The dashed line, and what it was drawn from.
    var line: MKPolyline?
    var coordinates: [RouteCoordinate] = []
}

extension MapView.Coordinator {
    /// How much larger the pin under an open card is drawn.
    static let trailDraftSelectedPinScale: CGFloat = 1.3
    private static let trailDraftPreviewLineWidth: CGFloat = 3
    private static let trailDraftPinResizeSeconds: TimeInterval = 0.2
    /// The short dash of a leg still being routed — see
    /// `MapTrailDraftOverlay.swift` for what the three weights mean.
    private static let trailDraftPreviewDashes = [2, 8]

    /// Brings the enlarged pin and the dashed line up to the card.
    func applyTrailDraftPreview(_ controller: TrailDraftController, isDrawing: Bool, on mapView: MKMapView) {
        let selected: UUID? = if isDrawing, case .stop(let id) = controller.selection { id } else { nil }
        if selected != trailDraftPreview.selectedStop {
            let previous = trailDraftPreview.selectedStop
            trailDraftPreview.selectedStop = selected
            for id in [previous, selected].compactMap(\.self) { resizeTrailDraftPin(id, on: mapView) }
        }

        let wanted = isDrawing ? controller.stopPreview : []
        guard wanted != trailDraftPreview.coordinates else { return }
        if let line = trailDraftPreview.line { mapView.removeOverlay(line) }
        trailDraftPreview.coordinates = wanted
        // One coordinate is a spot, not a line: nothing to join it to yet.
        guard wanted.count > 1 else {
            trailDraftPreview.line = nil
            return
        }
        let coordinates = wanted.map(\.clCoordinate)
        let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
        trailDraftPreview.line = line
        // The level the legs are drawn at, for the reason they are: the tile
        // overlay is opaque, so anything below it is buried.
        mapView.addOverlay(line, level: .aboveLabels)
    }

    /// The dashed line's renderer, or `nil` when this polyline is not it.
    func trailDraftPreviewRenderer(for polyline: MKPolyline, on mapView: MKMapView) -> MKPolylineRenderer? {
        guard polyline === trailDraftPreview.line else { return nil }
        return Self.trailDraftDashedRenderer(for: polyline, on: mapView)
    }

    /// A line that does not exist yet, in the short dash of a leg still
    /// being routed: the card's preview, and a stroke drawn with a finger
    /// while its route is worked out (`MapTrailDraftTracing.swift`).
    static func trailDraftDashedRenderer(for polyline: MKPolyline, on mapView: MKMapView) -> MKPolylineRenderer {
        let renderer = MKPolylineRenderer(polyline: polyline)
        #if os(macOS)
        renderer.strokeColor = NSColor(Color.accentColor)
        #else
        renderer.strokeColor = Self.trailDraftTint(on: mapView)
        #endif
        renderer.lineWidth = Self.trailDraftPreviewLineWidth
        renderer.lineJoin = .round
        renderer.lineCap = .round
        // swiftlint:disable:next legacy_objc_type
        renderer.lineDashPattern = Self.trailDraftPreviewDashes.map { NSNumber(value: $0) }
        return renderer
    }

    #if canImport(UIKit)
    /// The size a stop's pin is drawn at: larger while its card is up.
    func trailDraftPinTransform(for annotation: TrailDraftWaypointAnnotation) -> CGAffineTransform {
        guard annotation.waypointID == trailDraftPreview.selectedStop else { return .identity }
        let scale = Self.trailDraftSelectedPinScale
        return CGAffineTransform(scaleX: scale, y: scale)
    }

    /// Grows or shrinks one pin that is on screen. A pin that is not has no
    /// view, and is given its size when MapKit asks for one.
    private func resizeTrailDraftPin(_ id: UUID, on mapView: MKMapView) {
        guard let pin = trailDraftAnnotations.first(where: { $0.waypointID == id }),
              let view = mapView.view(for: pin) else { return }
        let transform = trailDraftPinTransform(for: pin)
        guard !UIAccessibility.isReduceMotionEnabled else {
            view.transform = transform
            return
        }
        UIView.animate(withDuration: Self.trailDraftPinResizeSeconds) { view.transform = transform }
    }
    #else
    private func resizeTrailDraftPin(_ id: UUID, on mapView: MKMapView) { /* no pins drawn by UIKit */ }
    #endif
}
