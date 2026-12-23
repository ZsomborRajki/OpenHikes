//
//  TrailPointQuery.swift
//  OpenHikes
//
//  The Overpass request behind a place search, and which tags count as a place.
//  ``PlaceSquareFile/kinds`` repeats the table for the tool that builds the
//  squares, and `PlaceSquareFileTests` holds the two together.
//
//  Most places have no name: about one waterfall in five and one spring in four
//  has one. So a row is built from the place's symbol and its distance along
//  the trail. `MKLocalSearch` finds names, so it cannot answer this.
//
//  Left out, measured on 2026-09-21 over 22 × 19 km around Berchtesgaden:
//
//  - `tourism=information`, 579 of 1,206 elements: guideposts and boards, which
//    would bury the line in pins. `amenity=toilets` is 55 more.
//  - `natural=cave_entrance` and `tourism=picnic_site`: no symbol fits them.
//  - *Junction* and *caution* have no kind. A junction in OpenStreetMap is a
//    guidepost, and a hazard is a judgement and not a tag.
//
//  Ways and relations are asked for only where a place is normally a building
//  or an enclosure. Huts need it. Asked for everywhere, it nearly triples the
//  answer, and almost all of that is car parks drawn as polygons.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// The Overpass request, and the table of what counts as a place.
nonisolated enum TrailPointQuery {
    /// The widest search this will ask Overpass about, in meters of radius.
    ///
    /// Set by density: its square is the box in this file's header, where a
    /// search answers 578 elements and 122 KB. Features grow with the area,
    /// unlike the relations ``CuratedTrailQuery/maximumOverpassRadiusMeters``
    /// is set for, so four times the radius would be some 8,000 elements and
    /// over a megabyte.
    static let maximumRadiusMeters: Double = 10_000

    /// How long Overpass may spend on it, in seconds. Under the client's own
    /// patience, so that the server gives up first and the app gets an answer
    /// and not a cancelled socket: see
    /// ``OverpassRequest/idleTimeout(forServerTimeout:)``.
    static let timeoutSeconds = 25

    /// How many of the answers are kept, drawn and listed: the best by
    /// ``TrailPointRanking``. Picked by argument and not measured.
    static let maximumResults = 40

    /// How many stored places a refused search may draw from. Wider than what
    /// is offered, because ``TrailPointStore`` answers those nearest the middle
    /// of the map, and ``TrailPointRanking`` then chooses among them by the
    /// line.
    static let maximumStoredResults = maximumResults * 5

    /// One kind of place: what OpenStreetMap calls it, and the symbol it is
    /// drawn as.
    struct Kind: Equatable, Sendable {
        let key: String
        let value: String
        let symbol: TrailPlaceSymbol
        /// Whether ways and relations are asked for as well as nodes: only
        /// where the thing is normally a building or an enclosure.
        let includesAreas: Bool

        init(_ key: String, _ value: String, _ symbol: TrailPlaceSymbol, includesAreas: Bool = false) {
            self.key = key
            self.value = value
            self.symbol = symbol
            self.includesAreas = includesAreas
        }
    }

    /// Everything this asks for, in the order a tie is broken in. Summits
    /// first, because a peak tagged as a viewpoint too is a summit; water
    /// before shelter, because a spring beside a hut is the thing looked for.
    static let kinds: [Kind] = [
        Kind("natural", "peak", .summit),
        Kind("natural", "saddle", .summit),
        Kind("waterway", "waterfall", .water),
        Kind("natural", "spring", .water),
        Kind("amenity", "drinking_water", .water),
        Kind("tourism", "alpine_hut", .shelter, includesAreas: true),
        Kind("tourism", "wilderness_hut", .shelter, includesAreas: true),
        Kind("amenity", "shelter", .shelter, includesAreas: true),
        Kind("tourism", "viewpoint", .viewpoint),
        Kind("tourism", "camp_site", .camp, includesAreas: true),
        Kind("amenity", "parking", .parking),
    ]

    /// The symbols a search can find, in ``kinds`` order: one switch in the
    /// maker each. Derived, so a symbol no kind maps to never gets a switch
    /// that could change nothing.
    static let searchableSymbols = Array(kinds.map(\.symbol).uniqued())

    /// The boxes a search of `area` asks about: one, two where it crosses the
    /// antimeridian, or none for a search wider than ``maximumRadiusMeters``,
    /// which is an answer and is drawn as a dimmed pill.
    /// ``CuratedTrailQuery/searchBoxes(for:)`` has a higher ceiling, so this
    /// one's guard comes first.
    static func searchBoxes(for area: CommunitySearchArea) -> [CuratedTrailQuery.BoundingBox] {
        guard area.radiusMeters > 0, area.radiusMeters <= maximumRadiusMeters else { return [] }
        return CuratedTrailQuery.searchBoxes(for: area)
    }

    /// Every place worth offering that touches one of `boxes`, of the kinds
    /// drawn as one of `symbols`. A union of filters, which lets an
    /// antimeridian search be one request. `nil` where that leaves nothing to
    /// ask for.
    static func query(
        in boxes: [CuratedTrailQuery.BoundingBox],
        symbols: Set<TrailPlaceSymbol> = Set(TrailPlaceSymbol.allCases)
    ) -> String? {
        let asked = kinds.filter { symbols.contains($0.symbol) }
        guard !boxes.isEmpty, !asked.isEmpty else { return nil }
        let filters = boxes.flatMap { box in
            asked.map { kind in
                let element = kind.includesAreas ? "nwr" : "node"
                return "  \(element)[\"\(kind.key)\"=\"\(kind.value)\"](\(box.overpassLiteral));"
            }
        }
        .joined(separator: "\n")
        return """
        [out:json][timeout:\(timeoutSeconds)];
        (
        \(filters)
        );
        out tags center;
        """
    }

    /// Which symbol `tags` describes, or `nil` for an element that has none of
    /// them, which a relation can bring with its members' tags.
    ///
    /// In ``kinds`` order, because an element often carries several of the tags
    /// and has to come back as the same symbol every time. Only the kinds asked
    /// for compete: a peak also tagged a viewpoint is a viewpoint while
    /// *Summits* is off.
    ///
    /// For an area, a way or a relation, only the kinds asked for as areas
    /// compete, because no other filter could have brought it. That is also
    /// what lets the squares answer as Overpass does: see
    /// ``PlaceSquareFile/isPlace(_:tags:)``.
    static func symbol(
        for tags: [String: String],
        among symbols: Set<TrailPlaceSymbol> = Set(TrailPlaceSymbol.allCases),
        isArea: Bool = false
    ) -> TrailPlaceSymbol? {
        kinds.first { kind in
            symbols.contains(kind.symbol) && (!isArea || kind.includesAreas) && tags[kind.key] == kind.value
        }?.symbol
    }
}
