//
//  TrailLineRoom.swift
//  OpenHikesShared
//
//  How much room a trail's line leaves under itself in the view that draws
//  it over a map: column by column, from the view's bottom edge up to the
//  lowest thing drawn there.
//
//  The Trail widget stands its elevation ribbon on its bottom edge, in the
//  room a rendered map leaves under the trail. That room is not a figure of
//  the widget's. It depends on the trail's shape, on which of the map's
//  shapes the widget fills and how much of it the fill crops, and on what is
//  drawn on the line there: an end mark reaches further down than the line
//  does. A height reckoned from the map's framing alone put the ribbon over
//  the start of a trail in a medium widget. So the room is measured from
//  what is drawn, in the view's own points, by the projection that draws it
//  (``TrailMapView/lineRoom(in:appearance:)``).
//
//  By column, because where matters: a trail whose lowest point is its start
//  leaves the least room over the first of the ribbon, which is where the
//  ribbon of a climb is lowest, and needs none of it.
//

import CoreGraphics
import Foundation

public struct TrailLineRoom: Sendable, Equatable {
    /// How wide a column is: narrow beside anything drawn on a line.
    static let columnWidth: CGFloat = 2

    /// The room in each column across the view, leading edge first, and
    /// `.infinity` where nothing of the line is drawn. Less than nothing
    /// where the line runs out of the view's foot.
    let columns: [CGFloat]

    /// The least room anywhere over `span` of the view's width.
    public func least(over span: ClosedRange<Double>) -> Double {
        guard let last = columns.indices.last else { return .infinity }
        let from = min(last, max(0, Int((span.lowerBound / Self.columnWidth).rounded(.down))))
        let upTo = min(last, max(from, Int((span.upperBound / Self.columnWidth).rounded(.down))))
        return columns[from...upTo].min() ?? .infinity
    }
}

extension TrailLineRoom {
    /// The room as it is taken: each thing drawn takes the columns it
    /// stands in, down to its foot.
    struct Cover {
        private(set) var columns: [CGFloat]
        private let size: CGSize

        init(size: CGSize) {
            let finite = size.width.isFinite && size.height.isFinite ? size : .zero
            self.size = finite
            let count = max(1, Int((max(0, finite.width) / TrailLineRoom.columnWidth).rounded(.up)))
            columns = [CGFloat](repeating: .infinity, count: count)
        }

        /// A mark, or one place on a line, that reaches `reach` each way
        /// from `point`. Taken for a square, which errs on the side of more
        /// room kept.
        mutating func add(_ point: CGPoint, reach: CGFloat) {
            guard point.x.isFinite, point.y.isFinite,
                  point.x + reach >= 0, point.x - reach < size.width else { return }
            let width = TrailLineRoom.columnWidth
            let from = max(0, Int(((point.x - reach) / width).rounded(.down)))
            let upTo = min(columns.count - 1, Int(((point.x + reach) / width).rounded(.down)))
            guard from <= upTo else { return }
            let room = size.height - point.y - reach
            for column in from...upTo { columns[column] = min(columns[column], room) }
        }

        /// A leg of a line that reaches `reach` to each side of it, walked
        /// a column at a time.
        ///
        /// Only the part of it near the view is walked. A line drawn over
        /// the map of a route it has since outgrown has legs far outside
        /// it, and they are no reason to walk there two points at a time.
        mutating func add(from: CGPoint, to: CGPoint, reach: CGFloat) {
            guard let across = Self.shares(from: from.x, to: to.x, within: -reach...(size.width + reach)),
                  let down = Self.shares(from: from.y, to: to.y, within: -reach...(size.height + reach))
            else { return }
            let lower = max(across.lowerBound, down.lowerBound), upper = min(across.upperBound, down.upperBound)
            guard lower <= upper else { return }
            func place(_ share: CGFloat) -> CGPoint {
                CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
            }
            let first = place(lower), last = place(upper)
            // No longer than the room it was cut to, whatever the rounding
            // of a far-off leg says.
            let length = min(
                hypot(last.x - first.x, last.y - first.y),
                hypot(size.width + reach * 2, size.height + reach * 2)
            )
            guard length.isFinite else { return }
            // Twice a column, so that no step falls further than the room
            // a square keeps over the stroke it stands for.
            let steps = max(1, Int((length * 2 / TrailLineRoom.columnWidth).rounded(.up)))
            for step in 0...steps {
                add(place(lower + (upper - lower) * CGFloat(step) / CGFloat(steps)), reach: reach)
            }
        }

        /// The shares of a leg, along one axis, that lie within `range`.
        private static func shares(
            from: CGFloat,
            to: CGFloat,
            within range: ClosedRange<CGFloat>
        ) -> ClosedRange<CGFloat>? {
            let run = to - from
            guard from.isFinite, run.isFinite else { return nil }
            guard run != 0 else { return range.contains(from) ? 0...1 : nil }
            let first = (range.lowerBound - from) / run, second = (range.upperBound - from) / run
            let lower = max(0, min(first, second)), upper = min(1, max(first, second))
            return lower <= upper ? lower...upper : nil
        }
    }
}

extension TrailStroke {
    /// How far from its middle each thing ``draw(_:liveFixPoint:style:marks:in:)``
    /// puts on a line reaches.
    struct Reach: Equatable {
        let line: CGFloat
        /// `nil` where the end is not marked.
        let start: CGFloat?
        let end: CGFloat?
        let hiker: CGFloat

        init(lineWidth: CGFloat, casing: Casing, ends: TrailEndMarks) {
            line = (lineWidth + (casing.line == nil ? 0 : Metrics.casingWidthBonus)) / 2
            start = ends == .neither ? nil : lineWidth * Metrics.startCasingShare / 2
            end = ends == .both ? lineWidth * Metrics.endCasingShare : nil
            hiker = (lineWidth * Metrics.fixRingShare + (casing == .onLightMap ? Metrics.fixRimBonus : 0)) / 2
        }
    }

    /// The room under `pieces` as they are drawn in a view of `size`.
    ///
    /// Never more than is there. The way ahead is taken at the line's full
    /// width, though it is drawn thinner, and a loop for having its end
    /// mark, though it is marked once.
    static func room(
        under pieces: Pieces,
        liveFixPoint: CGPoint?,
        reach: Reach,
        in size: CGSize
    ) -> TrailLineRoom {
        var cover = TrailLineRoom.Cover(size: size)
        for run in pieces.walked + pieces.paused {
            if let only = run.first, run.count == 1 { cover.add(only, reach: reach.line) }
            for (from, to) in zip(run, run.dropFirst()) { cover.add(from: from, to: to, reach: reach.line) }
        }
        if let start = pieces.start, let ring = reach.start { cover.add(start, reach: ring) }
        if let end = pieces.end, let mark = reach.end { cover.add(end, reach: mark) }
        if let liveFixPoint { cover.add(liveFixPoint, reach: reach.hiker) }
        return TrailLineRoom(columns: cover.columns)
    }
}
