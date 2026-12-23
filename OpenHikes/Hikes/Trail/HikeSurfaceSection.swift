//
//  HikeSurfaceSection.swift
//  OpenHikes
//
//  The surface breakdown: what is genuinely about surfaces.
//  ``TrailBreakdownSection`` draws it, and ``HikeTrailSection`` reads one off
//  a `Hike`, so that the write that fills it in invalidates that wrapper
//  rather than the detail screen, and so that a stranger's route, with no
//  `Hike`, draws the same section.
//

import Foundation
import SwiftUI

nonisolated extension TrailSurface: TrailCategoryPresentation {
    /// Paved is not gray, because gray belongs to the two categories that stand
    /// for missing data.
    var color: Color {
        switch self {
        case .paved: .blue
        case .gravel: .orange
        case .ground: .brown
        case .rock: .purple
        case .unknown: .gray
        case .unmapped: Color.gray.opacity(TrailBreakdownMetrics.unmappedOpacity)
        }
    }
}

struct TrailSurfaceSection: View {
    let breakdown: TrailSurfaceBreakdown
    /// See ``TrailBreakdownSection/titleFont``.
    var titleFont: Font = .headline

    var body: some View {
        TrailBreakdownSection(
            breakdown: breakdown,
            title: String(localized: "Surface"),
            source: String(localized: "Surfaces from OpenStreetMap"),
            identifier: "surface-bar",
            titleFont: titleFont
        )
    }
}
