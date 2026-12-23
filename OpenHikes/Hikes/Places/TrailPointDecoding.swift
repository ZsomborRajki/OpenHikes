//
//  TrailPointDecoding.swift
//  OpenHikes
//
//  Turning Overpass's answer, or a pre-built square's elements, into places.
//  The element is kept as ``TrailPlace/osm``, and the name is left as
//  OpenStreetMap has it, which is usually nothing.
//
//  An aborted query answers with HTTP 200, well-formed JSON and a `remark`: see
//  ``OverpassRequest/decode(_:from:)``.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum TrailPointDecoding {
    /// Every place in an `out tags center` response, in Overpass's order. An
    /// element with the tags of several kinds in `symbols` is drawn as the
    /// first of them: see ``TrailPointQuery/symbol(for:among:isArea:)``.
    static func found(
        in data: Data,
        showing symbols: Set<TrailPlaceSymbol> = Set(TrailPlaceSymbol.allCases)
    ) throws -> [TrailPlace] {
        try OverpassRequest.decode(Response.self, from: data)
            .elements
            .compactMap { found(in: $0, showing: symbols) }
    }

    /// One element as a place, or `nil` for one this app cannot draw: no type
    /// or id, no coordinate the projection can take, or none of the tags
    /// ``TrailPointQuery/kinds`` names, which would draw a plain pin that says
    /// nothing.
    private static func found(in element: Element, showing symbols: Set<TrailPlaceSymbol>) -> TrailPlace? {
        guard let type = element.type, let id = element.id,
              let latitude = element.lat ?? element.center?.lat,
              let longitude = element.lon ?? element.center?.lon
        else { return nil }
        return place(
            elementType: type,
            id: id,
            latitude: latitude,
            longitude: longitude,
            tags: element.tags,
            showing: symbols
        )
    }

    /// One element as a place, from its parts. An Overpass answer and a
    /// pre-built square are both read through this, so a place reads the same
    /// whichever brought it.
    static func place(
        elementType type: String,
        id: Int64,
        latitude: Double,
        longitude: Double,
        tags: [String: String],
        showing symbols: Set<TrailPlaceSymbol>
    ) -> TrailPlace? {
        guard let symbol = TrailPointQuery.symbol(for: tags, among: symbols, isArea: type != "node"),
              Mercator.isRepresentable(latitude: latitude, longitude: longitude)
        else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        return TrailPlace(
            coordinate: coordinate,
            // Bounded where it enters. Empty is how a place says it has no
            // name.
            name: BoundedText.boundedOrEmpty(tags["name"], to: .title),
            symbol: symbol,
            osm: TrailPlaceOSM(
                elementType: type,
                elementID: id,
                facts: TrailPlaceFact.facts(in: tags),
                wikidata: TrailPlaceOSM.wikidataItem(fromTag: tags["wikidata"])
            )
        )
    }
}

// MARK: - The wire format

nonisolated extension TrailPointDecoding {
    /// The point `out center` puts on a way or a relation.
    struct Center: Decodable {
        let lat: Double
        let lon: Double
    }

    struct Element: Decodable {
        /// Optional, so that a mirror that omitted one would cost that element
        /// and not the whole answer.
        let type: String?
        let id: Int64?
        let lat: Double?
        let lon: Double?
        let center: Center?
        let tags: [String: String]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decodeIfPresent(String.self, forKey: .type)
            id = try container.decodeIfPresent(Int64.self, forKey: .id)
            lat = try container.decodeIfPresent(Double.self, forKey: .lat)
            lon = try container.decodeIfPresent(Double.self, forKey: .lon)
            center = try container.decodeIfPresent(Center.self, forKey: .center)
            tags = try container.decodeIfPresent([String: String].self, forKey: .tags) ?? [:]
        }

        enum CodingKeys: String, CodingKey {
            case type = "type"
            case id = "id"
            case lat = "lat"
            case lon = "lon"
            case center = "center"
            case tags = "tags"
        }
    }

    nonisolated struct Response: OverpassAnswer {
        let elements: [Element]
        /// What the server says about a query it did not finish: see
        /// ``OverpassRequest/decode(_:from:)``.
        let remark: String?
    }
}
