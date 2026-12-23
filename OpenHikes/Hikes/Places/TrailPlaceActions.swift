//
//  TrailPlaceActions.swift
//  OpenHikes
//
//  A place card's buttons, measured at the width there is. Two caption lines
//  share a row, and taller captions move whole buttons to another. Measured,
//  because a fixed or an ideal width would reject even short English captions
//  on a standard phone.
//
//  The rule counts lines, not words: a long word broken across both lines still
//  passes, because a layout cannot tell the two apart.
//

import SwiftUI

struct TrailPlaceActions<Content: View>: View {
    /// One line of the buttons' caption at the default size, scaled with the
    /// caption's own text style.
    @ScaledMetric(relativeTo: TrailPlaceActionLabelStyle.captionStyle) private var captionLineHeight: CGFloat = 15
    @ViewBuilder let content: Content

    var body: some View {
        TrailPlaceActionLayout(captionLineHeight: captionLineHeight) { content }
            .buttonBorderShape(.roundedRectangle(radius: TrailPlaceActionLabelStyle.cornerRadius))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TrailPlaceActionLayout: Layout {
    let captionLineHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(width: proposal.width, subviews: subviews)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(width proposed: CGFloat?, subviews: Subviews) -> [CGRect] {
        TrailPlaceActionFrames.frames(
            width: proposed,
            ideal: subviews.map { $0.sizeThatFits(.unspecified) },
            captionLineHeight: captionLineHeight
        ) { width in
            subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        }
    }
}

/// The measured sizes are inputs, so a test needs no SwiftUI subviews.
nonisolated enum TrailPlaceActionFrames {
    private static let spacing: CGFloat = 8

    static func frames(
        width proposed: CGFloat?,
        ideal: [CGSize],
        captionLineHeight: CGFloat,
        measure: (CGFloat) -> [CGSize]
    ) -> [CGRect] {
        guard !ideal.isEmpty else { return [] }
        let available = proposed.flatMap { $0.isFinite ? $0 : nil }
        let width = max(0, available ?? (ideal.map(\.width).reduce(0, +) + spacing * CGFloat(ideal.count - 1)))
        var columns = ideal.count
        var sizes: [CGSize] = []
        while true {
            let columnWidth = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
            sizes = measure(columnWidth)
            if columns == 1 || zip(sizes, ideal).allSatisfy({ $0.height <= $1.height + captionLineHeight + 1 }) {
                break
            }
            columns = (columns + 1) / 2
        }
        let columnWidth = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        var result: [CGRect] = []
        var top: CGFloat = 0
        for start in stride(from: 0, to: ideal.count, by: columns) {
            let end = min(start + columns, ideal.count)
            let height = sizes[start..<end].map(\.height).max() ?? 0
            for index in start..<end {
                result.append(CGRect(
                    x: CGFloat(index - start) * (columnWidth + spacing), y: top, width: columnWidth, height: height
                ))
            }
            top += height + spacing
        }
        return result
    }
}
