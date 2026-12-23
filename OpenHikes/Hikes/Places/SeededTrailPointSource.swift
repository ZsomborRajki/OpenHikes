//
//  SeededTrailPointSource.swift
//  OpenHikes
//
//  Four places on and near the Thumsee loop, standing in for Overpass under
//  `--ui-test-trail-points=<seeded|refused>`. Without it a launch running tests
//  has no source, and *Places Around Trail* and *Mapped Here* are off the
//  screen.
//
//  Only the network is faked: the shipping code still drops a place that is not
//  near the line or the trailhead. So the places are shaped for the
//  `ThumseeLoopPlaces` fixture's own track:
//
//  - Two within ``NearbyPlaceSuggestions/matchRadiusMeters`` of the trailhead,
//    where the recording scenarios stand, and both more than 25 m from the
//    fixture's *Boathouse*, so the search along the trail does not fold them
//    into it.
//  - One with no name, so a row drawn from the kind alone is swept too.
//  - One far enough along to be in *Places Around Trail* and not on the
//    recording sheet.
//  - One about 420 m off the line, for a row under *Nearby* and a pale pin.
//

import Foundation
import OpenHikesData

#if DEBUG

nonisolated struct SeededTrailPointSource: TrailPointSourcing {
    enum Scenario: String, CaseIterable {
        case seeded = "seeded"
        case refused = "refused"

        /// The scenario a launch argument names, or `nil` for a launch that did
        /// not ask and must get no source.
        init?(argument: String?) {
            guard let argument, let named = Self(rawValue: argument) else { return nil }
            self = named
        }
    }

    let scenario: Scenario

    /// The first two are about 65 m and 110 m from the trailhead, the third a
    /// kilometer on, and the fourth about 420 m east of the loop's eastern
    /// edge.
    private static let carParkSpot = (latitude: 47.718823, longitude: 12.831149)
    private static let viewpointSpot = (latitude: 47.719219, longitude: 12.830877)
    private static let hutSpot = (latitude: 47.724008, longitude: 12.829098)
    private static let summitSpot = (latitude: 47.7215, longitude: 12.841363)
    /// Ids no real OpenStreetMap element has, so a seeded place can never be
    /// mistaken for a fetched one.
    private static let carParkID: Int64 = 9_100_001
    private static let viewpointID: Int64 = 9_100_002
    private static let hutID: Int64 = 9_100_003
    private static let summitID: Int64 = 9_100_004

    static let places: [TrailPlace] = [
        TrailPlace(
            latitude: carParkSpot.latitude,
            longitude: carParkSpot.longitude,
            name: "Thumsee Car Park",
            symbol: .parking,
            osm: TrailPlaceOSM(
                elementType: "way",
                elementID: carParkID,
                facts: [TrailPlaceFact(kind: .fee, value: "yes")]
            )
        ),
        TrailPlace(
            latitude: viewpointSpot.latitude,
            longitude: viewpointSpot.longitude,
            symbol: .viewpoint,
            osm: TrailPlaceOSM(
                elementType: "node",
                elementID: viewpointID,
                facts: [TrailPlaceFact(kind: .elevation, value: "532")]
            )
        ),
        TrailPlace(
            latitude: hutSpot.latitude,
            longitude: hutSpot.longitude,
            name: "Lakeshore Hut",
            symbol: .shelter,
            osm: TrailPlaceOSM(
                elementType: "node",
                elementID: hutID,
                facts: [
                    TrailPlaceFact(kind: .elevation, value: "540"),
                    TrailPlaceFact(kind: .openingHours, value: "May-Oct 10:00-18:00"),
                ]
            )
        ),
        TrailPlace(
            latitude: summitSpot.latitude,
            longitude: summitSpot.longitude,
            name: "Thumsee Kopf",
            symbol: .summit,
            osm: TrailPlaceOSM(
                elementType: "node",
                elementID: summitID,
                facts: [TrailPlaceFact(kind: .elevation, value: "712")],
                // The one seeded place Wikipedia knows: see
                // ``SeededWikidataPlaceSource``.
                wikidata: SeededWikidataPlaceSource.item
            )
        ),
    ]

    /// The area is ignored: the searches above already decide what is near
    /// enough.
    func places(near area: CommunitySearchArea, showing symbols: Set<TrailPlaceSymbol>) throws -> [TrailPlace] {
        switch scenario {
        case .seeded:
            return Self.places.filter { place in place.symbol.map(symbols.contains) ?? true }
        case .refused:
            throw URLError(.notConnectedToInternet)
        }
    }
}

#endif
