//
//  MapCoordinator+Pins.swift
//  OpenHikes
//
//  How a set of pins on the map is swapped for another, and how a screen opens
//  one of them.
//

import MapKit

extension MapView.Coordinator {
    /// Makes the pins in `storage` the ones `values` ask for, in that order.
    ///
    /// A pin still asked for is left on the map: taking it off would close a
    /// callout open on it, and putting it back drops it again in front of the
    /// hiker.
    ///
    /// - Parameters:
    ///   - stands: Whether a pin on the map stands for a value, once it has
    ///     taken on what changed. The maker has it asked on every frame of a
    ///     drag.
    ///   - make: `nil` for a value with no place on the map.
    func showPins<Pin: MKAnnotation, Value>(
        _ values: [Value],
        in storage: ReferenceWritableKeyPath<MapView.Coordinator, [Pin]>,
        on mapView: MKMapView,
        keeping stands: (Pin, Value) -> Bool,
        make: (Value) -> Pin?
    ) {
        var unclaimed = self[keyPath: storage]
        guard !unclaimed.elementsEqual(values, by: stands) else { return }
        var joined: [Pin] = []
        self[keyPath: storage] = values.compactMap { value in
            if let index = unclaimed.firstIndex(where: { stands($0, value) }) {
                return unclaimed.remove(at: index)
            }
            guard let pin = make(value) else { return nil }
            joined.append(pin)
            return pin
        }
        if !unclaimed.isEmpty {
            mapView.removeAnnotations(unclaimed)
            refreshOpenCallout(on: mapView)
        }
        if !joined.isEmpty { mapView.addAnnotations(joined) }
    }

    /// Opens the callout of the pin a request names, once for each request.
    ///
    /// A request whose pin is not on the map is kept, its token not yet
    /// recorded, because this runs again when the pins are republished.
    func selectPin(
        _ pin: (any MKAnnotation)?,
        token: Int,
        applied: ReferenceWritableKeyPath<MapView.Coordinator, Int?>,
        on mapView: MKMapView
    ) {
        guard let pin, self[keyPath: applied] != token else { return }
        self[keyPath: applied] = token
        mapView.selectAnnotation(pin, animated: true)
    }
}
