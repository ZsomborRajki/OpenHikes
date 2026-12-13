//
//  HikeRowMark.swift
//  OpenHikes
//
//  What a hike's row leads with: the hike's own line, in white on a rounded
//  tile of the hike's colour (``TrailLineTile``). This is the leaf that reads
//  the line, so that nothing above it does.
//
//  ## Where the line comes from
//
//  The read the library makes of every hike's line for the map
//  (``LibraryLines``), which fits the row's line as well, through an object
//  of this hike's own (``LibraryLines/rowLine(of:)``). So a list reads no
//  route, and a line landing redraws this view for its hike and nothing above
//  it: the row, the list and the sheet do not read the line.
//
//  ## A hike with no line to draw
//
//  A recording's draft has no line until Stop writes one, so its tile says
//  that it is being recorded, beside the badge that names the phase. A
//  finished hike's line is read a moment after launch, newest first, and its
//  tile is the colour alone until then: a stand-in symbol would be swapped
//  for the line a moment later, on every row at once.
//

import OpenHikesData
import SwiftUI

struct HikeRowMark: View {
    let hike: Hike
    /// Optional for the reason every leaf's is: a preview or a hosted suite
    /// builds a row with no app model above it.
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
