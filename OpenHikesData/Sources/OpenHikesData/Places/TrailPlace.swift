//
//  TrailPlace.swift
//  OpenHikesData
//
//  A place worth marking on a trail: a spring, a saddle, a hut, a junction.
//
//  ``TrailPlace`` is the value and ``TrailPoint`` the row it is stored as, so
//  that a draft and the map can hold places without a `ModelContext`. On screen
//  the word is *place*.
//
//  ``TrailPlace/symbol`` is `nil` for a place that makes no claim, such as a
//  `<wpt>` whose `<sym>` this app has no glyph for. It draws a plain pin; any
//  default would invent a fact about the place.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesShared

/// What kind of place this is, from the set the picker offers.
///
/// The raw value is both the id stored in ``TrailPoint/symbolID`` and the
/// `<sym>` written into GPX, whose convention its capitals follow. It is never
/// shown: the app's label is.
///
/// **Append-only**, like every raw value in a mirrored column: a case that goes
/// away leaves rows on other devices that ``named(_:)`` can only answer with
/// `nil`.
nonisolated public enum TrailPlaceSymbol: String, CaseIterable, Codable, Hashable, Sendable {
    // Alphabetical, as the linter wants, and the order the picker draws.
    case camp = "Camp"
    case caution = "Caution"
    case junction = "Junction"
    case parking = "Parking"
    case shelter = "Shelter"
    case summit = "Summit"
    case viewpoint = "Viewpoint"
    case water = "Water"

    public var systemImageName: String {
        switch self {
        case .viewpoint: "binoculars.fill"
        case .water: "drop.fill"
        case .shelter: "house.fill"
        case .junction: "arrow.triangle.branch"
        case .parking: "parkingsign"
        case .summit: "mountain.2.fill"
        case .camp: "tent.fill"
        case .caution: "exclamationmark.triangle.fill"
        }
    }

    /// The symbol a stored id names, or `nil` for an empty column or a case a
    /// later version added on another device.
    public static func named(_ id: String) -> Self? { Self(rawValue: id) }
}

/// One marked place, as everything that is not the store sees it.
///
/// `Codable` because the draft is written down as these (`TrailDraftRecord`).
/// Keyed on ``id`` and never on the coordinate: two places dropped on one spot
/// are two rows.
nonisolated public struct TrailPlace: Codable, Hashable, Identifiable, Sendable {
    /// How close a found place has to be to a marked one to be taken for it,
    /// whatever it is called. The maker holds a search to it against every
    /// place, and a hike's searches only against those with no OpenStreetMap
    /// element (`TrailPlaceHolding`). ``Hike/addPlace(_:in:now:)`` does not
    /// hold a new place to it.
    public static let alreadyMarkedMeters: Double = 25

    public let id: UUID
    public var latitude: Double
    public var longitude: Double
    /// What the hiker called it, or empty for a place without a name, which is
    /// shown by its `displayName`.
    public var name: String
    /// What kind of place it is, or `nil` for one that makes no claim: see the
    /// file header.
    public var symbol: TrailPlaceSymbol?
    /// Anything else worth saying about it, or empty.
    public var note: String
    /// The OpenStreetMap element this place is and what its tags say, or `nil`
    /// for a place that did not come from there, such as an imported `<wpt>`.
    /// It decides ``isHikersOwn``.
    public var osm: TrailPlaceOSM?

    public init(
        latitude: Double,
        longitude: Double,
        name: String = "",
        symbol: TrailPlaceSymbol? = nil,
        note: String = "",
        osm: TrailPlaceOSM? = nil,
        id: UUID = UUID()
    ) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.name = name
        self.symbol = symbol
        self.note = note
        self.osm = osm
    }

    public init(
        coordinate: CLLocationCoordinate2D,
        name: String = "",
        symbol: TrailPlaceSymbol? = nil,
        note: String = "",
        osm: TrailPlaceOSM? = nil,
        id: UUID = UUID()
    ) {
        self.init(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            name: name,
            symbol: symbol,
            note: note,
            osm: osm,
            id: id
        )
    }

    public var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    public var routeCoordinate: RouteCoordinate {
        RouteCoordinate(latitude: latitude, longitude: longitude)
    }

    public var systemImageName: String {
        symbol?.systemImageName ?? "mappin"
    }

    /// Whether this place is the hiker's own to describe.
    ///
    /// A place from OpenStreetMap takes photographs and nothing else: its name
    /// and kind are corrected on openstreetmap.org, which its card links to.
    /// One the hiker made, or one read out of a `.gpx`, can be renamed,
    /// re-kinded and annotated. Both can be removed.
    public var isHikersOwn: Bool { osm == nil }
}

/// An OpenStreetMap element, and the tags on it a hiker would want to read.
nonisolated public struct TrailPlaceOSM: Codable, Hashable, Sendable {
    /// Without ``kinds``, which is never written down.
    private enum CodingKeys: String, CodingKey {
        case elementID = "elementID"
        case elementType = "elementType"
        case facts = "facts"
        case wikidata = "wikidata"
    }

    /// `node`, `way` or `relation`, as Overpass spells it.
    public let elementType: String
    public let elementID: Int64
    public var facts: [TrailPlaceFact] = []
    /// The Wikidata item the `wikidata` tag names, or `nil` where it does not
    /// name exactly one: see ``wikidataItem(fromTag:)``. What the place card
    /// asks Wikidata about, and never shown itself.
    public var wikidata: String?
    /// Every kind the element's tags name, the preferred one first: a peak can
    /// be a viewpoint too. For a search's screens, whose kinds are switched off
    /// and on. A place that is kept has the one kind in ``TrailPlace/symbol``.
    public var kinds: [TrailPlaceSymbol] = []

    /// The element types Overpass answers with. Anything else in a stored row
    /// or a shared file is no element.
    public static let elementTypes: Set<String> = ["node", "way", "relation"]

    /// The longest item number read. Wikidata's have nine digits, and a number
    /// longer than this names nothing.
    private static let maximumItemDigits = 12

    /// The one Wikidata item a `wikidata` tag names, as `Q` and its number.
    ///
    /// A lowercase `q` and padding are read as the item they mean. A list such
    /// as `Q1;Q2` is `nil`, because picking one would guess which describes the
    /// place, and so is anything else, such as a URL or a label.
    public static func wikidataItem(fromTag tag: String?) -> String? {
        guard let trimmed = tag?.trimmingCharacters(in: .whitespacesAndNewlines),
              let first = trimmed.first, first == "Q" || first == "q"
        else { return nil }
        let digits = trimmed.dropFirst()
        guard (1...maximumItemDigits).contains(digits.count),
              digits.first != "0",
              digits.allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        return "Q\(digits)"
    }

    /// The element a place-page link names, as a GPX `<link>` written by
    /// ``url`` carries it. `nil` for any other URL.
    public init?(url: URL) {
        guard url.host() == "www.openstreetmap.org" || url.host() == "openstreetmap.org" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, Self.elementTypes.contains(parts[0]),
              let id = Int64(parts[1]), id > 0 else { return nil }
        self.init(elementType: parts[0], elementID: id)
    }

    public init(
        elementType: String,
        elementID: Int64,
        facts: [TrailPlaceFact] = [],
        wikidata: String? = nil,
        kinds: [TrailPlaceSymbol] = []
    ) {
        self.elementType = elementType
        self.elementID = elementID
        self.facts = facts
        self.wikidata = wikidata
        self.kinds = kinds
    }

    /// An element's type and number: the key every place search sorts out
    /// duplicates by. Never the whole ``TrailPlaceOSM``, whose `Hashable`
    /// counts ``facts`` and ``wikidata``, which can differ between two reads of
    /// one hut.
    public struct Element: Hashable, Sendable {
        public let type: String
        public let id: Int64

        public init(type: String, id: Int64) {
            self.type = type
            self.id = id
        }
    }

    public var element: Element {
        Element(type: elementType, id: elementID)
    }

    public func isSameElement(as other: Self) -> Bool {
        element == other.element
    }

    /// The element's page, where the rest is read and corrected.
    public var url: URL? {
        URL(string: "https://www.openstreetmap.org/\(elementType)/\(elementID)")
    }
}

/// One thing OpenStreetMap says about a place, such as its opening hours.
nonisolated public struct TrailPlaceFact: Codable, Hashable, Sendable {
    /// The tags read. The raw value is the tag, and ``allCases`` is the order a
    /// place sheet lists them in.
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case access = "access"
        case capacity = "capacity"
        case description = "description"
        case drinkingWater = "drinking_water"
        case elevation = "ele"
        case fee = "fee"
        case openingHours = "opening_hours"
        case operatorName = "operator"
        case phone = "phone"
        case website = "website"

        public static let allCases: [Self] = [
            .elevation, .description, .drinkingWater, .openingHours, .fee,
            .access, .capacity, .operatorName, .phone, .website,
        ]

        /// The tag, then the other keys OpenStreetMap uses for it.
        public var tagKeys: [String] {
            switch self {
            case .phone: [rawValue, "contact:phone"]
            case .website: [rawValue, "contact:website", "url"]
            default: [rawValue]
            }
        }
    }

    public let kind: Kind
    /// The tag's value as written, bounded when read: see ``facts(in:)``.
    public let value: String

    /// Every fact `tags` states, in display order. Bounded, because the values
    /// arrive off the wire.
    public static func facts(in tags: [String: String]) -> [Self] {
        Kind.allCases.compactMap { kind in
            kind.tagKeys
                .firstNonNil { BoundedText.bounded(tags[$0], to: .keywords) }
                .map { Self(kind: kind, value: $0) }
        }
    }

    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }
}

// MARK: - Where a place sits on the line

/// How far along a line a place is, and how far off it. The second says whether
/// the first means anything: a place two kilometers from a line is not at 2.3
/// km of it.
nonisolated public struct TrailPlaceAnchor: Equatable, Sendable {
    public var distanceAlongRouteMeters: Double
    public var offRouteMeters: Double

    /// How far off the line a place may sit and still be labeled by where it
    /// sits along it. Generous, because it is a label: a hut a little off the
    /// path is still *the hut at 4.1 km*. Nothing is sensitive to the exact
    /// number.
    public static let describableOffRouteMeters: Double = 250

    public var describesTheRoute: Bool {
        offRouteMeters <= Self.describableOffRouteMeters
    }

    /// How far off the line a place may sit and still be one a hiker passes,
    /// which is what a save keeps (``TrailPlaceOrder/touched(_:along:)``).
    ///
    /// The slack is for a hut, which Overpass answers as the center of its
    /// building, and for a summit whose path stops short of the survey point.
    /// The same figure as `TrailWalkPolicy.reachedEndProximityMeters`.
    public static let touchedOffRouteMeters: Double = 50

    public init(distanceAlongRouteMeters: Double, offRouteMeters: Double) {
        self.distanceAlongRouteMeters = distanceAlongRouteMeters
        self.offRouteMeters = offRouteMeters
    }
}

/// One place with where it sits along the line: what a list row and a callout
/// are built from.
nonisolated public struct TrailPlaceRow: Equatable, Identifiable, Sendable {
    public var place: TrailPlace
    /// `nil` where there is no line to measure against, or the place is too far
    /// off it to be described by it.
    public var anchor: TrailPlaceAnchor?
    /// How far off the line the place is, kept when ``anchor`` is dropped for
    /// being too far off: *Places Around Trail* sorts and filters by it. `nil`
    /// only where there is no line.
    public var offRouteMeters: Double?

    public var id: UUID { place.id }

    public init(place: TrailPlace, anchor: TrailPlaceAnchor? = nil, offRouteMeters: Double? = nil) {
        self.place = place
        self.anchor = anchor
        self.offRouteMeters = offRouteMeters ?? anchor?.offRouteMeters
    }

    /// Whether a hiker walking the line passes it, by
    /// ``TrailPlaceAnchor/touchedOffRouteMeters``.
    public var isOnTheLine: Bool {
        offRouteMeters.map { $0 <= TrailPlaceAnchor.touchedOffRouteMeters } ?? false
    }
}

nonisolated public enum TrailPlaceOrder {
    /// Where each place sits along `route`, by identity. The route is walked
    /// once for all the places, because it is thousands of points and they are
    /// a handful. Empty for a route with fewer than two points.
    public static func anchors(
        of places: [TrailPlace],
        along route: [RouteCoordinate]
    ) -> [UUID: TrailPlaceAnchor] {
        guard route.count > 1, !places.isEmpty else { return [:] }
        let coordinates = route.map { point in
            CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
        }
        // Read out once: ``TrailPlace/clCoordinate`` is computed, and the loop
        // below would build one for every segment of every place.
        let targets = places.map { place in (id: place.id, coordinate: place.clCoordinate) }
        var best: [UUID: TrailPlaceAnchor] = [:]
        best.reserveCapacity(places.count)
        var traveled: Double = 0
        // A paused leg is neither distance nor trail (``RouteBoundary``), so
        // only walked legs are measured against and add up, as on
        // ``RouteProfile``'s axis.
        for leg in route.trailRuns.walkedLegs {
            let start = coordinates[leg]
            let end = coordinates[leg + 1]
            let length = RouteGeometry.distanceMeters(from: start, to: end)
            for target in targets {
                let projection = RouteGeometry.project(
                    target.coordinate,
                    onSegmentFrom: start,
                    to: end
                )
                let candidate = TrailPlaceAnchor(
                    distanceAlongRouteMeters: traveled + length * projection.fraction,
                    offRouteMeters: projection.offRouteMeters
                )
                // Nearest to the line wins, not first along it: a trail that
                // doubles back passes a place twice.
                guard let existing = best[target.id] else {
                    best[target.id] = candidate
                    continue
                }
                if candidate.offRouteMeters < existing.offRouteMeters {
                    best[target.id] = candidate
                }
            }
            traveled += length
        }
        return best
    }

    /// The places a hiker walking `route` passes, in the order given: what a
    /// save keeps. A search puts everything near the line on the drawing, such
    /// as a summit across the valley. Empty for a route with fewer than two
    /// points.
    public static func touched(
        _ places: [TrailPlace],
        along route: [RouteCoordinate]
    ) -> [TrailPlace] {
        let anchors = anchors(of: places, along: route)
        return places.filter { place in
            guard let anchor = anchors[place.id] else { return false }
            return anchor.offRouteMeters <= TrailPlaceAnchor.touchedOffRouteMeters
        }
    }

    /// `places` in the order they are met walking the line. A place that cannot
    /// be measured, because there is no line yet, keeps the order given and has
    /// no anchor. It is never dropped.
    public static func ordered(
        _ places: [TrailPlace],
        along route: [RouteCoordinate]
    ) -> [TrailPlaceRow] {
        ordered(places, anchors: anchors(of: places, along: route))
    }

    /// The same, for a caller that has kept the anchors, which are the
    /// expensive half. A place missing from `anchors` comes after every
    /// measured one. It rests on `sorted(by:)` being stable: places that tie
    /// keep the order given.
    public static func ordered(
        _ places: [TrailPlace],
        anchors: [UUID: TrailPlaceAnchor]
    ) -> [TrailPlaceRow] {
        guard !anchors.isEmpty else {
            return places.map { TrailPlaceRow(place: $0, anchor: nil) }
        }
        return places
            .sorted { left, right in
                switch (anchors[left.id], anchors[right.id]) {
                // A tie is left to the stable sort, so the list never
                // reshuffles.
                case let (lhs?, rhs?): return lhs.distanceAlongRouteMeters < rhs.distanceAlongRouteMeters
                case (_?, nil): return true
                case (nil, _): return false
                }
            }
            .map { place in
                let anchor = anchors[place.id]
                // An anchor too far off to describe the route still sorts the
                // place, and is dropped only here, where it would be shown.
                return TrailPlaceRow(
                    place: place,
                    anchor: anchor?.describesTheRoute == true ? anchor : nil,
                    offRouteMeters: anchor?.offRouteMeters
                )
            }
    }
}
