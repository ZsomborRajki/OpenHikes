//
//  HikeLineSketchShapes.swift
//  OpenHikes
//
//  The two shapes a row's tile draws a ``HikeLineSketch`` with: its line,
//  and the dot where the walk began (``TrailLineTile``).
//
//  Apart from the tile, which is body code alone and left out of the
//  coverage measurement (`Scripts/coverage-exclusions.txt`), because these
//  lay points into a rectangle, and that is held by `HikeLineSketchTests`.
//

import SwiftUI

/// A sketch's runs, laid into the shape's rectangle.
nonisolated struct HikeLineSketchLine: Shape {
    let sketch: HikeLineSketch

    func path(in rect: CGRect) -> Path {
        Path(sketch.path(in: rect))
    }
}

/// The dot on the point a sketch's line begins at, `size` across.
nonisolated struct HikeLineSketchStart: Shape {
    let sketch: HikeLineSketch
    let size: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let start = sketch.start else { return Path() }
        let center = sketch.place(start, in: rect)
        return Path(ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
    }
}
