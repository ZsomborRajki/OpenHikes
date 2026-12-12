//
//  HikeRowMark.swift
//  OpenHikes
//
//  What a hike's row leads with: the hike's own line, in white on a rounded
//  tile of the hike's colour.
//
//  It was a hiking figure in a circle, the same on every row. The colour
//  stays, because it is how a row is matched to its line on the map, and the
//  figure gives way to the one drawing no other hike has: its line, with a
//  dot where the walk began. A tile rather than a circle, by the owner's
//  decision, and because a line fitted to a square uses a square's corners.
//
//  ## Where the line comes from
//
//  The outline the library keeps of every hike for the map (``LibraryLines``),
//  through an object of this hike's own (``LibraryLines/rowLine(of:)``). So a
//  list reads no route, and a line landing redraws this view for its hike and
//  nothing above it: the row, the list and the sheet do not read the line.
//
//  ## A hike with no line to draw
//
//  A recording's draft has no line until Stop writes one, so its tile says
//  that it is being recorded, beside the badge that names the phase. A
//  finished hike's line is read a moment after launch, newest first, and its
//  tile is the colour alone until then: a stand-in figure would be swapped
//  for the line a moment later, on every row at once.
//

import OpenHikesData
import SwiftUI

struct HikeRowMark: View {
    /// The tile's corner, for a tile ``TrailListRowMetrics/leadingSize``
    /// square: a quarter of its side, as the hike's header tile was.
    private static let cornerRadius: CGFloat = 9.5
    /// The clear edge between the tile and the line's square.
    private static let inset: CGFloat = 7
    private static let lineWidth: CGFloat = 2
    /// The dot where the walk began, a little over two lines across.
    private static let startDotSize: CGFloat = 4.5
    /// The symbol a recording's tile carries, in points.
    private static let recordingSymbolSize: CGFloat = 18

    let hike: Hike
    /// Optional for the reason every leaf's is: a preview or a hosted suite
    /// builds a row with no app model above it.
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    var body: some View {
        let sketch = appModel?.libraryLines.rowLine(of: hike.id).sketch
        ZStack {
            if let sketch {
                HikeLineSketchLine(sketch: sketch)
                    .stroke(.white, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round))
                HikeLineSketchStart(sketch: sketch, size: Self.startDotSize)
                    .fill(.white)
            } else if hike.isRecording {
                Image(systemName: "record.circle")
                    .font(.system(size: Self.recordingSymbolSize, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(Self.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(hike.tintOpaque, in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        // Decoration: the row's title and subtitle say which hike this is,
        // and ``TrailListRow`` hides the leading view anyway.
        .accessibilityHidden(true)
    }
}

/// A sketch's runs, laid into the shape's rectangle.
nonisolated private struct HikeLineSketchLine: Shape {
    let sketch: HikeLineSketch

    func path(in rect: CGRect) -> Path {
        Path(sketch.path(in: rect))
    }
}

/// The dot on the point a sketch's line begins at.
nonisolated private struct HikeLineSketchStart: Shape {
    let sketch: HikeLineSketch
    let size: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let start = sketch.start else { return Path() }
        let center = sketch.place(start, in: rect)
        return Path(ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
    }
}
