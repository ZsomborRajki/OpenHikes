//
//  HikeTrailSection.swift
//  OpenHikes
//
//  What the ground of a saved hike is like, in one card: what it runs on, and
//  how hard it is.
//
//  The two were sections of their own, each under its own heading and each
//  on the bare sheet, between cards. They answer one question, so they share
//  a heading and a card, as rows of a Maps place card's *Good to Know* do.
//  Each keeps its bar, its legend and the sentence crediting OpenStreetMap,
//  which says how much of the route that measurement covers and so is not
//  the same sentence twice.
//
//  This is the view that reads the breakdowns off the `Hike`, for the reason
//  ``TrailSurfaceSection``'s header gives: the write that fills them in — see
//  ``HikeTrailAnalysis`` — redraws this card and nothing above it.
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
