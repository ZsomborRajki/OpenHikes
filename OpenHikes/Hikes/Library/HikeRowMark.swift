//
//  HikeRowMark.swift
//  OpenHikes
//
//  What a hike's row leads with: its own line on a tile of its color. This is
//  the leaf that reads the line (``LibraryLines/rowLine(of:)``), so that one
//  landing redraws this view and nothing above it.
//
//  A line lands a moment after launch, and until then its tile is the color
//  alone: a stand-in symbol would be swapped for the line on every row at once.
//

import OpenHikesData
import SwiftUI

struct HikeRowMark: View {
    let hike: Hike
    /// Optional, because a preview or a hosted suite builds a row with no app
    /// model above it.
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    var body: some View {
        TrailLineTile(
            sketch: appModel?.libraryLines.rowLine(of: hike.id).sketch,
            tint: hike.tintOpaque
        ) {
            if hike.isRecording {
                TrailLineTileSymbol(systemName: "record.circle")
            }
        }
    }
}
