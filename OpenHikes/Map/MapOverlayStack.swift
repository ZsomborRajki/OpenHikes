//
//  MapOverlayStack.swift
//  OpenHikes
//
//  Every overlay goes on at `.aboveLabels`: the map's tiles are opaque there
//  and paint over every lower level. So what lies on top is a matter of
//  position within that one level.
//

import MapKit

/// What shares the level, from the ground up.
///
/// An overlay put on with `addOverlay` has no place and lies over all of these:
/// the live recording, the maker's trail, *Edit Route*'s covers and a finished
/// walk's stretches.
enum MapOverlayPlace: Comparable {
    // In the order they lie in, not the alphabet's.
    // swiftlint:disable sorted_enum_cases
    case tiles
    case hikingRoutes
    /// *Offline Maps*' outlines, filled where an area is downloaded.
    case countries
    case sharedHikes
    case library
    /// Over the library, whose faded lines would fade it too.
    case preview
    /// The selected hike's line, whole, and its stretches over it.
    case route
    case inferred
    /// Last, so that a stretch both paused and inferred shows the pause.
    case paused
    // swiftlint:enable sorted_enum_cases
}

/// Puts overlays on the map in the order of ``MapOverlayPlace``, whichever
/// arrives first.
final class MapOverlayStack {
    private final class Entry {
        let place: MapOverlayPlace

        init(_ place: MapOverlayPlace) {
            self.place = place
        }
    }

    /// Weak, so that a place goes with its overlay. An `ObjectIdentifier` would
    /// outlive it, and a later overlay at the same address would inherit it.
    private let entries = NSMapTable<AnyObject, Entry>(
        keyOptions: [.weakMemory, .objectPointerPersonality],
        valueOptions: .strongMemory
    )

    /// Puts `overlays` over what lies at `place` already, in the order given,
    /// and moves nothing that is drawn.
    ///
    /// By index, because `insertOverlay(_:above:)` puts each one *just* above
    /// what it names, and a loop naming one overlay stacks them in reverse.
    func insert(_ overlays: [any MKOverlay], at place: MapOverlayPlace, on mapView: MKMapView) {
        let drawn = mapView.overlays(in: .aboveLabels)
        let index = drawn.firstIndex { overlay in
            entries.object(forKey: overlay).map { $0.place > place } ?? true
        } ?? drawn.count
        for (offset, overlay) in overlays.enumerated() {
            entries.setObject(Entry(place), forKey: overlay)
            mapView.insertOverlay(overlay, at: index + offset, level: .aboveLabels)
        }
    }
}
