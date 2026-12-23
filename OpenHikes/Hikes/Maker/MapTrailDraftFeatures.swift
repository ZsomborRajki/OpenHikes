//
//  MapTrailDraftFeatures.swift
//  OpenHikes
//
//  A tap on one of the map's own labels while a trail is being drawn:
//  "Watzmann" answers with Watzmann, not with the address of the slope under
//  it.
//
//  The label becomes the maker's dropped pin, carrying the name it shows.
//  That name is the feature's own `title`: an `MKMapItemRequest` would spend
//  a request on the same word.
//
//  **The label wins over the maker's own tap, either way round.** One touch
//  reaches both, and nothing orders the tap recognizer against MapKit's
//  selection. A close that lands first is undone by the selection, and a tap
//  that lands beside a named pin whose card has just opened leaves it open
//  (``MapView/Coordinator/handleTrailDraftTap(at:in:)``).
//

import MapKit
import OpenHikesData
import OpenHikesShared

extension MapView.Coordinator {
    /// The labels a tap may select while drawing: the places on the map, and
    /// peaks, passes, lakes and valleys.
    private static let trailDraftSelectableFeatures: MKMapFeatureOptions = [.pointsOfInterest, .physicalFeatures]

    /// Makes the map's labels selectable exactly while the maker is up over
    /// Apple's own base map. Under a ``TileOverlay`` the labels are not drawn,
    /// and a tap would land on one the hiker cannot see. Called whenever the
    /// draft is observed and whenever the tile source changes.
    func refreshTrailDraftFeatureSelection(on mapView: MKMapView) {
        let isDrawing = trailDraftController?.isEditing == true
        let wanted: MKMapFeatureOptions = isDrawing && tileOverlay == nil
            ? Self.trailDraftSelectableFeatures
            : []
        guard mapView.selectableMapFeatures != wanted else { return }
        mapView.selectableMapFeatures = wanted
    }

    /// Turns a selected label into the maker's dropped pin, named after it, and
    /// opens its card. Answers whether the selection was the maker's to answer.
    func selectTrailDraftFeature(_ annotation: (any MKAnnotation)?, on mapView: MKMapView) -> Bool {
        guard let feature = annotation as? MKMapFeatureAnnotation else { return false }
        // Deselected whatever happens: a label selected as the maker closes
        // would otherwise open MapKit's own callout.
        mapView.deselectAnnotation(feature, animated: false)
        guard let controller = trailDraftController, controller.isEditing else { return true }
        let point = mapView.convert(feature.coordinate, toPointTo: mapView)
        let leg = trailDraftLegIndex(at: point, in: mapView).flatMap { index in
            trailDraftLegs.indices.contains(index) ? trailDraftLegs[index].ends : nil
        }
        controller.dropPin(TrailDraftDroppedPinSpot(
            coordinate: feature.coordinate,
            leg: leg,
            name: BoundedText.boundedOrEmpty(feature.title ?? "", to: .title)
        ))
        HapticMoment.targetHit.play()
        return true
    }

    /// Whether the card that is up is a named pin's, dropped within a thumb of
    /// `point`: the label this same touch selected.
    func isNamedTrailDraftPin(near point: CGPoint, in mapView: MKMapView) -> Bool {
        guard let controller = trailDraftController, controller.selection == .droppedPin,
              let spot = controller.droppedPin, !spot.name.isEmpty else {
            return false
        }
        let pin = mapView.convert(spot.clCoordinate, toPointTo: mapView)
        return hypot(point.x - pin.x, point.y - pin.y) <= Self.lineTapTolerancePoints
    }
}
