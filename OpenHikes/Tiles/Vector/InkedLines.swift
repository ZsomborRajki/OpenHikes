//
//  InkedLines.swift
//  OpenHikes
//
//  Lines of set text stacked one under the next, each centred: a point's
//  name broken between words, a place's name, and the numbers on a road's
//  plate. Carto pulls a wrapped name's lines together, so a halo of a unit
//  or more reaches into the line above it. Drawn a line at a time, halo
//  then ink, each later halo would cover the foot of the letters above it,
//  where a descender meets an accent: so every halo is drawn first, then
//  every letter. One type keeps that order for every stack on a tile.
//

import CoreGraphics
import CoreText

nonisolated struct InkedLines {
    let lines: [InkedText]
    /// Added between one line's foot and the next line's top; negative
    /// where the lines are pulled together.
    let spacing: CGFloat

    init(_ lines: [InkedText], spacing: CGFloat = 0) {
        self.lines = lines
        self.spacing = spacing
    }

    var size: CGSize {
        CGSize(
            width: lines.map(\.width).max() ?? 0,
            height: lines.reduce(0) { $0 + $1.ascent + $1.descent } + spacing * CGFloat(max(lines.count - 1, 0))
        )
    }

    /// Each line centred across `frame` from its top down, into a context
    /// whose y runs down: every halo first, so none covers a letter of the
    /// line above it.
    func draw(in frame: CGRect, context: CGContext) {
        let baselines = baselines(in: frame)
        for (line, baseline) in zip(lines, baselines) {
            line.drawHalo(at: baseline, context: context)
        }
        for (line, baseline) in zip(lines, baselines) {
            line.drawInk(at: baseline, context: context)
        }
    }

    /// Where each line's baseline starts, centred across `frame`.
    func baselines(in frame: CGRect) -> [CGPoint] {
        var top = frame.minY
        return lines.map { line in
            defer { top += line.ascent + line.descent + spacing }
            return CGPoint(x: frame.midX - line.width / 2, y: top + line.ascent)
        }
    }
}
