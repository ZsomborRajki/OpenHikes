//
//  HikeLineSketchShapes.swift
//  OpenHikes
//
//  The two shapes ``TrailLineTile`` draws a ``HikeLineSketch`` with. Apart from
//  the tile, which is body code left out of the coverage measurement, because
//  these hold arithmetic.
//

import SwiftUI

nonisolated struct HikeLineSketchLine: Shape {
    let sketch: HikeLineSketch

    func path(in rect: CGRect) -> Path {
        Path(sketch.path(in: rect))
    }
}

/// The dot where the walk began, `size` across.
nonisolated struct HikeLineSketchStart: Shape {
    let sketch: HikeLineSketch
    let size: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let start = sketch.start else { return Path() }
        let center = sketch.place(start, in: rect)
        return Path(ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
    }
}
