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
    var place: TrailPlace
    var title: String
    var subtitle: String?
    /// ``subtitle`` as VoiceOver is given it, with the distance in words.
    var spokenSubtitle: String?
    /// How far along the trail it sits, when that can be said.
    var distanceAlongRouteMeters: Double?
    var facts: [TrailPlaceFact]
    var openStreetMapURL: URL?
    /// The Wikidata item the place links to: see ``WikidataPlaceSection``.
    var wikidataItem: String?
    /// See ``TrailPlace/isHikersOwn``.
    var isEditable: Bool

    var systemImage: String { place.systemImageName }
    var tint: Color { place.tint }
    var coordinate: CLLocationCoordinate2D { place.clCoordinate }
    var note: String { place.note }

    var provenance: String {
        isEditable
            ? String(localized: "Added by you")
            : String(localized: "From OpenStreetMap")
    }

    /// `nil` for a place the hike no longer has, which closes the screen.
    @MainActor
    init?(hike: Hike, placeID: UUID, on line: ShownLine? = nil, preparedBy rows: HikePlaceRows? = nil) {
        guard let row = hike.placeRow(id: placeID, on: line, preparedBy: rows) else { return nil }
        self.init(row: row)
    }

    init(row: TrailPlaceRow) {
        place = row.place
        title = row.place.displayName
        distanceAlongRouteMeters = row.anchor?.distanceAlongRouteMeters
        // The kind is left out when it is already the title, so an unnamed
        // spring does not read "Water · Water".
        let kind = row.place.name.isEmpty ? nil : row.place.symbol?.label
        let along = row.anchor?.distanceAlongRouteMeters
        subtitle = TrailPlaceCard.subtitle(kind: kind, distance: along)
        spokenSubtitle = TrailPlaceCard.subtitle(kind: kind, distance: along, isSpoken: true)
        facts = row.place.osm?.facts ?? []
        openStreetMapURL = row.place.osm?.url
        wikidataItem = row.place.osm?.wikidata
        isEditable = row.place.isHikersOwn
    }
}
