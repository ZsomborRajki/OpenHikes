//
//  HikeDifficultySection.swift
//  OpenHikes
//
//  The SAC-scale difficulty breakdown: how demanding each stretch of trail is.
//
//  Split exactly as ``TrailSurfaceSection`` is, and for its reasons — the
//  drawing is ``TrailBreakdownSection``'s, shared with surface; what is here is
//  the colours and the wording. What reads a breakdown off a ``Hike``, so the
//  write filling it in redraws the section rather than the detail screen, is
//  ``HikeTrailSection``, which draws the two in one card.
//

import Foundation
import OpenHikesData
import SwiftUI

nonisolated extension TrailDifficulty: TrailCategoryPresentation {
    /// Where this grade sits on the scale the map colours a line on — one
    /// step per SAC grade, so the six grades are the six shades. `nil` for
    /// the two ways of not knowing, which have no place on a scale of how
    /// hard something is.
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

/// The section itself, for anything holding a measured breakdown — see
/// ``TrailSurfaceSection``, which it mirrors.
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
