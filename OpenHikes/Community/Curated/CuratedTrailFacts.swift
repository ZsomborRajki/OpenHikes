//
//  CuratedTrailFacts.swift
//  OpenHikes
//
//  What OpenStreetMap says about a waymarked route, beyond its line.
//
//  Measured coverage on named `route=hiking` relations: `osmc:symbol` about
//  100%, `network` 99%, `operator` 65 to 70%, `from` and `to` 59% in the Alps
//  and 88% in the UK. `distance` is on 2% in the Alps and never used: a length
//  is always measured from the line.
//
//  Everything here is optional, and a screen draws only the rows it has.
//

import Foundation
import OpenHikesData

/// The colors `osmc:symbol` draws a waymark in. A closed set, because an
/// unknown color has to become no color rather than a default: a red blaze
/// called gray is worse than one called by its number.
nonisolated enum WaymarkColor: String, CaseIterable, Hashable, Sendable {
    case black = "black"
    case blue = "blue"
    case brown = "brown"
    /// OpenStreetMap writes it `grey`, and the raw value is its word.
    case gray = "grey" // swiftlint:disable:this american_spelling_in_copy
    case green = "green"
    case orange = "orange"
    case purple = "purple"
    case red = "red"
    case white = "white"
    case yellow = "yellow"

    /// The color `raw` names, or `nil`. Trimmed and lowercased first, because
    /// it is text people edit by hand.
    init?(osmColor raw: String?) {
        guard let trimmed = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !trimmed.isEmpty,
            let match = Self(rawValue: trimmed)
        else { return nil }
        self = match
    }

    var displayName: String {
        switch self {
        case .black: String(localized: "Black")
        case .blue: String(localized: "Blue")
        case .brown: String(localized: "Brown")
        case .gray: String(localized: "Gray")
        case .green: String(localized: "Green")
        case .orange: String(localized: "Orange")
        case .purple: String(localized: "Purple")
        case .red: String(localized: "Red")
        case .white: String(localized: "White")
        case .yellow: String(localized: "Yellow")
        }
    }
}

/// The waymark a hiker follows on the ground: its color, its number, or both.
nonisolated struct TrailWaymark: Hashable, Sendable {
    var color: WaymarkColor?
    /// The route number as it is painted, from OSM's `ref`.
    var reference: String?

    /// The waymark `osmc:symbol`, `colour` and `ref` describe, or `nil` when
    /// they describe nothing.
    ///
    /// Only the first component of `osmc:symbol` is read, the color the route
    /// is drawn in: `red:red:white_bar:411:black` is a red route. The rest
    /// describes a painted shape, a vocabulary of hundreds. `colour` is the
    /// fallback.
    init?(osmcSymbol: String?, color: String?, reference: String?) {
        let symbolColor = osmcSymbol?
            .split(separator: ":", omittingEmptySubsequences: false)
            .first
            .map(String.init)
        self.color = WaymarkColor(osmColor: symbolColor)
            ?? WaymarkColor(osmColor: color)
        self.reference = BoundedText.bounded(reference, to: .credit)
        guard self.color != nil || self.reference != nil else { return nil }
    }

    /// Whichever halves there are. With the word *waymark*, because "Red" or
    /// "411" beside a distance reads as another measurement.
    var displayName: String {
        switch (color, reference) {
        case let (color?, reference?): String(localized: "\(color.displayName) waymark \(reference)")
        case let (color?, nil): String(localized: "\(color.displayName) waymark")
        case let (nil, reference?): String(localized: "Waymark \(reference)")
        case (nil, nil): ""
        }
    }
}

/// Whether a route brings the hiker back to where they parked. See
/// ``CuratedTrailFacts/trailShape(roundtrip:route:)``.
nonisolated enum TrailShape: Hashable, Sendable {
    /// Ends where it began.
    case loop
    /// Ends somewhere else.
    case pointToPoint

    var displayName: String {
        switch self {
        case .loop: String(localized: "Loop")
        case .pointToPoint: String(localized: "Point to point")
        }
    }
}

/// Everything OpenStreetMap says about a curated route that is not its line.
nonisolated struct CuratedTrailFacts: Hashable, Sendable {
    var waymark: TrailWaymark?
    var shape: TrailShape?
    /// Where the route begins, in OSM's `from`.
    var origin: String?
    /// Where it ends, in OSM's `to`.
    var destination: String?
    /// What it passes on the way, in OSM's `via`.
    var via: String?
    /// The body that maintains and signs it, in OSM's `operator`.
    var maintainer: String?
    /// Where to read more, in OSM's `website`: see
    /// ``CuratedTrailFacts/link(_:)``.
    var website: URL?

    /// Whether there is nothing here at all, and so no section to draw.
    var isEmpty: Bool {
        waymark == nil && shape == nil && origin == nil && destination == nil
            && via == nil && maintainer == nil && website == nil
    }

    /// "Mülenen to Rölleren", "From Mülenen", "To Rölleren", or `nil`.
    var journey: String? {
        switch (origin, destination) {
        case let (origin?, destination?): String(localized: "\(origin) to \(destination)")
        case let (origin?, nil): String(localized: "From \(origin)")
        case let (nil, destination?): String(localized: "To \(destination)")
        case (nil, nil): nil
        }
    }
}

nonisolated extension CuratedTrailFacts {
    /// The facts `tags` carries, with `route` deciding the shape where the tags
    /// do not.
    init(tags: [String: String], route: [RouteCoordinate]) {
        waymark = TrailWaymark(
            osmcSymbol: tags["osmc:symbol"],
            color: tags["colour"], // swiftlint:disable:this american_spelling_in_copy
            reference: tags["ref"]
        )
        shape = Self.trailShape(roundtrip: tags["roundtrip"], route: route)
        origin = BoundedText.bounded(tags["from"], to: .credit)
        destination = BoundedText.bounded(tags["to"], to: .credit)
        via = BoundedText.bounded(tags["via"], to: .credit)
        maintainer = BoundedText.bounded(tags["operator"], to: .credit)
        website = Self.link(tags["website"])
    }

    /// The shape `roundtrip` claims, or the one the line shows; `nil` when
    /// there is neither a tag nor a line.
    ///
    /// The tag first: a mapper who wrote `roundtrip=yes` knows what the two
    /// ends may not show. It is on 15% of Alpine relations. A line's ends are
    /// often opposite sides of one car park, so they close within
    /// ``RouteShape/closingToleranceMeters``.
    ///
    /// Not named `shape`: a static member with a stored property's name cannot
    /// be reached through `Self.` in the initializer that sets it.
    static func trailShape(roundtrip: String?, route: [RouteCoordinate]) -> TrailShape? {
        switch roundtrip?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "yes": return .loop
        case "no": return .pointToPoint
        default: break
        }
        guard let first = route.first, let last = route.last, route.count > 1 else {
            return nil
        }
        let gap = RouteGeometry.distanceMeters(
            from: first.clCoordinate,
            to: last.clCoordinate
        )
        return gap <= RouteShape.closingToleranceMeters ? .loop : .pointToPoint
    }

    /// The web address `raw` names, if it is `http` or `https`. `URL(string:)`
    /// accepts far more, and this is free text off a public database, handed to
    /// `openURL`.
    static func link(_ raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else { return nil }
        return url
    }
}
