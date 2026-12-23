//
//  HikeDifficultySection.swift
//  OpenHikes
//
//  The SAC-scale difficulty breakdown: how demanding each stretch of trail
//  is. Split as ``TrailSurfaceSection`` is, and for its reasons.
//

import Foundation
import SwiftUI

nonisolated extension TrailDifficulty: TrailCategoryPresentation {
    /// One step per SAC grade on the scale the map colors a line on, and `nil`
    /// for the two ways of not knowing, which have no place on it.
    var shade: RouteShade? {
        switch self {
        case .hiking: .easiest
        case .mountainHiking: .easy
        case .demandingMountainHiking: .moderate
        case .alpineHiking: .hard
        case .demandingAlpineHiking: .harder
        case .difficultAlpineHiking: .hardest
        case .unknown, .unmapped: nil
        }
    }

    var color: Color {
        if let shade { return shade.color }
        return self == .unmapped ? Color.gray.opacity(TrailBreakdownMetrics.unmappedOpacity) : .gray
    }
}

struct TrailDifficultySection: View {
    let breakdown: TrailDifficultyBreakdown
    /// See ``TrailBreakdownSection/titleFont``.
    var titleFont: Font = .headline

    var body: some View {
        TrailBreakdownSection(
            breakdown: breakdown,
            title: String(localized: "Difficulty"),
            source: String(localized: "Difficulty grades from OpenStreetMap (SAC scale)"),
            identifier: "difficulty-bar",
            titleFont: titleFont
        )
    }
}
