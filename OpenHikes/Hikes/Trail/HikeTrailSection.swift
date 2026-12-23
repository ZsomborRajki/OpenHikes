//
//  HikeTrailSection.swift
//  OpenHikes
//
//  What the ground of a saved hike is like, in one card: what it runs on, and
//  how hard it is. Each keeps its own sentence crediting OpenStreetMap,
//  because that says how much of the route the measurement covers.
//
//  The view that reads the breakdowns off the `Hike`, so that the write that
//  fills them in (``HikeTrailAnalysis``) redraws this card and nothing above
//  it.
//

import OpenHikesData
import SwiftUI

/// Absent until OpenStreetMap has answered for this hike's route, and drawn
/// with whichever of the two it answered.
struct HikeTrailSection: View {
    private static let blockPadding: CGFloat = 14
    private static let blockTitle: Font = .subheadline.weight(.semibold)

    let hike: Hike

    var body: some View {
        let surface = hike.surfaceBreakdown
        let difficulty = hike.difficultyBreakdown
        if surface != nil || difficulty != nil {
            PlaceCardList(title: String(localized: "Trail")) {
                if let surface {
                    TrailSurfaceSection(breakdown: surface, titleFont: Self.blockTitle)
                        .padding(.vertical, Self.blockPadding)
                }
                if let difficulty {
                    TrailDifficultySection(breakdown: difficulty, titleFont: Self.blockTitle)
                        .padding(.vertical, Self.blockPadding)
                }
            }
        }
    }
}
