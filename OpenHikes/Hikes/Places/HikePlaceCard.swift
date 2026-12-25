//
//  HikePlaceCard.swift
//  OpenHikes
//
//  What a saved hike's place screen says about one place, worked out from the
//  hike as it is now.
//

import CoreLocation
import OpenHikesData
import SwiftUI

struct HikePlaceCard: Equatable {
    let row: TrailPlaceRow

    var place: TrailPlace { row.place }
    var title: String { place.displayName }
    var subtitle: String? { subtitle(isSpoken: false) }
    /// ``subtitle`` as VoiceOver is given it, with the distance in words.
    var spokenSubtitle: String? { subtitle(isSpoken: true) }
    var facts: [TrailPlaceFact] { place.osm?.facts ?? [] }
    var openStreetMapURL: URL? { place.osm?.url }
    /// The Wikidata item the place links to: see ``WikidataPlaceSection``.
    var wikidataItem: String? { place.osm?.wikidata }
    /// See ``TrailPlace/isHikersOwn``.
    var isEditable: Bool { place.isHikersOwn }

    var systemImage: String { place.systemImageName }
    var tint: Color { place.tint }
    var coordinate: CLLocationCoordinate2D { place.clCoordinate }
    var note: String { place.note }

    var provenance: String {
        isEditable
            ? String(localized: "Added by you")
            : String(localized: "From OpenStreetMap")
    }

    /// The kind is left out when it is already the title, so an unnamed spring
    /// does not read "Water · Water".
    private func subtitle(isSpoken: Bool) -> String? {
        TrailPlaceCard.subtitle(
            kind: place.name.isEmpty ? nil : place.symbol?.label,
            distance: row.anchor?.distanceAlongRouteMeters,
            isSpoken: isSpoken
        )
    }
}

extension HikePlaceCard {
    /// `nil` for a place the hike no longer has, which closes the screen.
    @MainActor
    init?(hike: Hike, placeID: UUID, on line: ShownLine? = nil, preparedBy rows: HikePlaceRows? = nil) {
        guard let row = hike.placeRow(id: placeID, on: line, preparedBy: rows) else { return nil }
        self.init(row: row)
    }
}
