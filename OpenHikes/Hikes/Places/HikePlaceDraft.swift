//
//  HikePlaceDraft.swift
//  OpenHikes
//
//  What *Add Place* has been told so far, before anything is on the hike.
//
//  An `@Observable` class and not a value, because the name is written once a
//  keystroke. Held as one value, a read of any part of it would be a read of
//  all of it, and every keystroke would redraw the whole form. The name, the
//  kind and the note are observed apart here, and each of ``HikePlaceAdder``'s
//  views reads only what it shows.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

/// Where a place about to be added stands, and the id it will be added under.
/// Decided here and not at *Add*, so the pin standing in for the place and the
/// place itself are one row to the map.
nonisolated struct HikePlaceSpot: Hashable, Sendable {
    let id: UUID
    let latitude: Double
    let longitude: Double

    init(_ coordinate: CLLocationCoordinate2D, id: UUID = UUID()) {
        self.id = id
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

@Observable
final class HikePlaceDraft {
    /// What a place is until the hiker says otherwise: most often the view.
    nonisolated static let defaultKind: TrailPlaceSymbol = .viewpoint

    /// Starts as the kind's own name and not as a prompt, by the owner's
    /// decision.
    var name = HikePlaceDraft.defaultKind.label
    private(set) var symbol: TrailPlaceSymbol? = HikePlaceDraft.defaultKind
    var note = ""

    /// See ``LocationManager``'s deinit.
    nonisolated deinit { /* intentionally empty */ }

    /// Changes the kind, and the name with it while the name is still the old
    /// kind's own. A name the hiker typed stays.
    func setKind(_ kind: TrailPlaceSymbol?) {
        if name.trimmingCharacters(in: .whitespacesAndNewlines) == Self.label(of: symbol) {
            name = Self.label(of: kind)
        }
        symbol = kind
    }

    /// The form's title: the name, or the kind's label when the field is blank.
    var displayName: String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.isEmpty else { return typed }
        return TrailPlace.unnamedName(for: symbol)
    }

    /// The place as it would go onto the hike. A name that only repeats the
    /// kind is stored blank, as every other unnamed place is, which keeps a
    /// card from saying "Viewpoint · Viewpoint".
    func place(at spot: HikePlaceSpot) -> TrailPlace {
        let bounded = BoundedText.boundedOrEmpty(name, to: .title)
        return TrailPlace(
            coordinate: spot.coordinate,
            name: bounded == Self.label(of: symbol) ? "" : bounded,
            symbol: symbol,
            note: BoundedText.boundedOrEmpty(note, to: .notes),
            id: spot.id
        )
    }

    /// The pin standing in for the place. It has no name, so typing one does
    /// not redraw every pin on the map.
    func placeholder(at spot: HikePlaceSpot) -> TrailPlaceRow {
        TrailPlaceRow(
            place: TrailPlace(coordinate: spot.coordinate, symbol: symbol, id: spot.id),
            anchor: nil
        )
    }

    private static func label(of kind: TrailPlaceSymbol?) -> String {
        kind?.label ?? ""
    }
}
