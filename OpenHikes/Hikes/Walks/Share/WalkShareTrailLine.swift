//
//  WalkShareTrailLine.swift
//  OpenHikes
//
//  The trail's line as a share card draws it, in the route box and on the map.
//

import CoreGraphics

/// The trail, faint, with the covered stretches over it, or firm when there
/// are none: a trail edited since the walk. A dot where it starts and a ring
/// where it ends. It has a thin casing rather than a shadow, which reads as a
/// smudge under a line this thin.
nonisolated struct WalkShareTrailLine: Sendable {
    /// In units, as the casing's is.
    static let lineWidth: CGFloat = 4.5

    // swiftlint:disable no_magic_numbers
    static let box = Self(
        casingWidth: 1.2,
        faintWidthShare: 0.6,
        faintOpacity: 0.4,
        markRadiusShare: 1.1,
        markRingShare: 1.25
    )
    static let map = Self(
        casingWidth: 1.5,
        faintWidthShare: 0.7,
        faintOpacity: 0.55,
        markRadiusShare: 1.25,
        markRingShare: 1.5
    )
    // swiftlint:enable no_magic_numbers

    let casingWidth: CGFloat
    /// Of the line's width, for the trail under the covered stretches.
    let faintWidthShare: CGFloat
    let faintOpacity: CGFloat
    /// Of the line's width.
    let markRadiusShare: CGFloat
    /// Of the casing's width.
    let markRingShare: CGFloat

    /// - Parameters:
    ///   - trail: one line per walked run, in `context`'s points.
    ///   - unit: ``WalkShareMetrics/unit(for:)``, times the box's scale in a
    ///     box.
    func draw(
        trail: [[CGPoint]],
        walked: [[CGPoint]],
        color: CGColor,
        casing: CGColor,
        unit: CGFloat,
        in context: CGContext
    ) {
        let width = Self.lineWidth * unit
        let edge = casingWidth * unit
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // One stroke for all the runs, so nothing is drawn across a pause and
        // the faint line does not darken where its runs overlap. `opacity` is a
        // share of the color's own, because a casing can be see-through already.
        func stroke(_ lines: [[CGPoint]], _ color: CGColor, opacity: CGFloat, width: CGFloat) {
            guard !lines.isEmpty else { return }
            context.setStrokeColor(color.copy(alpha: color.alpha * opacity) ?? color)
            context.setLineWidth(width)
            for points in lines {
                context.addLines(between: points)
            }
            context.strokePath()
        }
        func paint(_ lines: [[CGPoint]], opacity: CGFloat, width: CGFloat) {
            stroke(lines, casing, opacity: opacity, width: width + edge * 2)
            stroke(lines, color, opacity: opacity, width: width)
        }
        if walked.isEmpty {
            paint(trail, opacity: 1, width: width)
        } else {
            paint(trail, opacity: faintOpacity, width: width * faintWidthShare)
            paint(walked, opacity: 1, width: width)
        }
        guard let start = trail.first?.first, let finish = trail.last?.last else { return }
        let radius = width * markRadiusShare
        // The picture must not show through the marks.
        let solid = casing.copy(alpha: 1) ?? casing
        func mark(at center: CGPoint, fill: CGColor, ring: CGColor) {
            let dot = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.setFillColor(fill)
            context.fillEllipse(in: dot)
            context.setStrokeColor(ring)
            context.setLineWidth(edge * markRingShare)
            context.strokeEllipse(in: dot)
        }
        // A loop ends on its start, and one mark says both.
        if hypot(finish.x - start.x, finish.y - start.y) > radius * 2 {
            mark(at: finish, fill: solid, ring: color)
        }
        mark(at: start, fill: color, ring: solid)
    }
}
