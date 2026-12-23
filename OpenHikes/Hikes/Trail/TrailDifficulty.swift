//
//  TrailDifficulty.swift
//  OpenHikes
//
//  The hiking grades a hiker plans around, from OpenStreetMap's `sac_scale`
//  tag.
//

import Foundation

/// How demanding a stretch of trail is: the Swiss Alpine Club's six grades,
/// one to one, and two ways of not knowing. Presented in ``displayOrdering``,
/// not in the order declared.
nonisolated enum TrailDifficulty: String, CaseIterable, Codable, Hashable, Sendable, TrailCategory {
    /// Broken terrain; continuous use of hands required.
    case alpineHiking = "alpine_hiking"
    /// Exposed and technically demanding; rope experience an advantage.
    case demandingAlpineHiking = "demanding_alpine_hiking"
    /// Narrow, exposed path; hands may be needed for balance on short sections.
    case demandingMountainHiking = "demanding_mountain_hiking"
    /// Glacier or high-alpine ground; full mountaineering equipment required.
    case difficultAlpineHiking = "difficult_alpine_hiking"
    /// A well-marked path on a gentle gradient.
    case hiking = "hiking"
    /// Clear path on steeper terrain; surefootedness helpful.
    case mountainHiking = "mountain_hiking"
    /// Matched to a trail, but OSM records no `sac_scale` tag.
    case unknown = "unknown"
    /// No OSM trail near this stretch.
    case unmapped = "unmapped"

    /// Easiest first, with the two "no data" categories last.
    static let displayOrdering: [Self] = [
        .hiking, .mountainHiking, .demandingMountainHiking,
        .alpineHiking, .demandingAlpineHiking, .difficultAlpineHiking,
        .unknown, .unmapped,
    ]

    var displayName: String {
        switch self {
        case .hiking: String(localized: "Hiking")
        case .mountainHiking: String(localized: "Mountain Hiking")
        case .demandingMountainHiking: String(localized: "Demanding Mountain Hiking")
        case .alpineHiking: String(localized: "Alpine Hiking")
        case .demandingAlpineHiking: String(localized: "Demanding Alpine Hiking")
        case .difficultAlpineHiking: String(localized: "Difficult Alpine Hiking")
        case .unknown: String(localized: "Unknown")
        case .unmapped: String(localized: "Not mapped")
        }
    }

    var summary: String {
        switch self {
        case .hiking: String(localized: "Marked path, gentle terrain")
        case .mountainHiking: String(localized: "Steeper path, surefootedness helpful")
        case .demandingMountainHiking: String(localized: "Hands occasionally needed for balance")
        case .alpineHiking: String(localized: "Broken terrain, hands used continuously")
        case .demandingAlpineHiking: String(localized: "Exposed, technically demanding")
        case .difficultAlpineHiking: String(localized: "Full mountaineering equipment required")
        case .unknown: String(localized: "Mapped trail, untagged difficulty")
        case .unmapped: String(localized: "No mapped trail nearby")
        }
    }
}

// MARK: - OSM classification

nonisolated extension TrailDifficulty {
    /// The grades' raw values are OSM's own words for them. ``unmapped`` has
    /// one too, and a tag that spells it is a way with no known grade, not a
    /// stretch with no way.
    init(sacScale: String?) {
        let tag = sacScale?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let grade = tag.flatMap(Self.init(rawValue:)) ?? .unknown
        self = grade.isSurveyed ? grade : .unknown
    }

    init(edge: TrailGraphEdge) {
        self.init(sacScale: edge.sacScale)
    }
}
