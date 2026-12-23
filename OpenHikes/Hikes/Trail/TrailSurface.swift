//
//  TrailSurface.swift
//  OpenHikes
//
//  The surface categories a hiker plans around, and the mapping from
//  OpenStreetMap's much longer `surface` vocabulary onto them.
//

import Foundation

/// What a stretch of route is underfoot. Presented in ``displayOrdering``,
/// not in the order declared.
nonisolated enum TrailSurface: String, CaseIterable, Codable, Hashable, Sendable, TrailCategory {
    /// Loose but engineered.
    case gravel = "gravel"
    /// Natural and unengineered.
    case ground = "ground"
    /// Sealed and hard, boardwalk included.
    case paved = "paved"
    case rock = "rock"
    /// Matched to a trail, but OSM records nothing about its surface.
    case unknown = "unknown"
    /// No OSM trail near this stretch at all. Apart from ``unknown``, because
    /// one is a gap in tagging and the other a gap in the map.
    case unmapped = "unmapped"

    /// Hardest first, with the two "no data" categories last. Also the
    /// tie-break when two surfaces cover the same distance.
    static let displayOrdering: [Self] = [
        .paved, .gravel, .ground, .rock, .unknown, .unmapped,
    ]

    var displayName: String {
        switch self {
        case .paved: String(localized: "Paved")
        case .gravel: String(localized: "Gravel")
        case .ground: String(localized: "Ground")
        case .rock: String(localized: "Rock")
        case .unknown: String(localized: "Unknown")
        case .unmapped: String(localized: "Not mapped")
        }
    }

    var summary: String {
        switch self {
        case .paved: String(localized: "Asphalt, concrete, paving stones")
        case .gravel: String(localized: "Gravel and compacted hardcore")
        case .ground: String(localized: "Dirt, grass, sand, mud")
        case .rock: String(localized: "Bare rock and scree")
        case .unknown: String(localized: "Mapped trail, untagged surface")
        case .unmapped: String(localized: "No mapped trail nearby")
        }
    }
}

// MARK: - OSM classification

nonisolated extension TrailSurface {
    private static let pavedValues: Set<String> = [
        "paved", "asphalt", "chipseal", "concrete", "concrete:lanes",
        "concrete:plates", "paving_stones", "paving_stones:lanes",
        "grass_paver", "sett", "cobblestone", "unhewn_cobblestone", "bricks",
        "brick", "metal", "metal_grid", "wood", "stone", "rubber", "tartan",
        "acrylic",
    ]
    private static let gravelValues: Set<String> = [
        "gravel", "fine_gravel", "compacted", "pebblestone", "shells",
        "gravel_turf",
    ]
    private static let groundValues: Set<String> = [
        "unpaved", "ground", "dirt", "earth", "soil", "grass", "mud", "sand",
        "woodchips", "snow", "ice", "salt", "clay",
    ]
    private static let rockValues: Set<String> = [
        "rock", "bare_rock", "scree", "stepping_stones",
    ]

    /// Classifies one OSM way. `tracktype` is a firmness grade rather than a
    /// material, so it is consulted only when `surface` is missing; roughly a
    /// fifth of the untagged tracks in a typical alpine region carry one.
    init(osmSurface surface: String?, tracktype: String? = nil) {
        if let surface, let category = Self.category(forSurface: surface) {
            self = category
            return
        }
        if let tracktype, let category = Self.category(forTracktype: tracktype) {
            self = category
            return
        }
        self = .unknown
    }

    init(edge: TrailGraphEdge) {
        self.init(osmSurface: edge.surface, tracktype: edge.tracktype)
    }

    private static func category(forSurface value: String) -> Self? {
        // OSM allows `surface=gravel;dirt` for a way that changes partway
        // along, and does not say where: the leading value is the best answer
        // there is.
        let normalized = normalized(value.split(separator: ";").first.map(String.init) ?? value)
        guard !normalized.isEmpty else { return nil }
        if pavedValues.contains(normalized) { return .paved }
        if gravelValues.contains(normalized) { return .gravel }
        if groundValues.contains(normalized) { return .ground }
        if rockValues.contains(normalized) { return .rock }
        return nil
    }

    /// grade1 is solid, grade2 and grade3 the gravel range, and grade4 and
    /// grade5 soil and grass.
    private static func category(forTracktype value: String) -> Self? {
        switch normalized(value) {
        case "grade1": .paved
        case "grade2", "grade3": .gravel
        case "grade4", "grade5": .ground
        default: nil
        }
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
