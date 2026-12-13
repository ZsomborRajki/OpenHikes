//
//  WalkShareLayout+Placement.swift
//  OpenHikes
//
//  The rules that keep a share card's boxes on the card and line them up:
//  inside the margins, clear of the wordmark, and pulled onto the lines a
//  dragged box comes close to: the card's two middles, its margins, and the
//  edges and middles of the other boxes.
//
//  A box held against a margin is stored as against it (0 or 1 on that
//  axis) rather than as the centre it was drawn at, so it stays against the
//  margin when its size changes: a longer name on the next trail, a figure
//  switched on, the card backing. The clamp is what draws it there.
//

import CoreGraphics
import Foundation

/// The lines a dragged box is sitting on, which the editor draws while the
/// finger is down.
nonisolated struct WalkShareGuides: Equatable, Sendable {
    /// Where an upright line stands, in the card's points.
    var vertical: CGFloat?
    /// Where a level line lies.
    var horizontal: CGFloat?

    static let empty = Self(vertical: nil, horizontal: nil)

    var isEmpty: Bool { vertical == nil && horizontal == nil }
}

/// Where a box is drawn, and what it would be stored as if let go there.
nonisolated struct WalkShareTarget: Equatable, Sendable {
    /// The box's centre as drawn, in the card's points.
    var center: CGPoint
    var guides: WalkShareGuides
    /// The centre to store, as a fraction of the card: ``center`` over the
    /// card's size, except 0 or 1 on an axis the box is held against a
    /// margin on.
    var stored: CGPoint

    var isSnapped: Bool { !guides.isEmpty }
}

nonisolated extension WalkShareLayout {
    /// The part of a card of `canvas` points a box may be in: inside the
    /// margins, and above the wordmark's band.
    static func safeFrame(on canvas: CGSize) -> CGRect {
        let margin = canvas.width * edgeMargin
        return CGRect(
            x: margin,
            y: margin,
            width: max(0, canvas.width - margin * 2),
            height: max(0, canvas.height * (1 - wordmarkBand) - margin)
        )
    }

    /// The centre a box of `boxSize` points may have on a card of `canvas`
    /// points, nearest to `proposed`: inside the margins and clear of the
    /// wordmark's band. A box too big to fit is centred on the room there is.
    static func clampedCenter(_ proposed: CGPoint, boxSize: CGSize, canvas: CGSize) -> CGPoint {
        let safe = safeFrame(on: canvas)
        func clamp(_ value: CGFloat, half: CGFloat, from lower: CGFloat, to upper: CGFloat) -> CGFloat {
            guard half * 2 < upper - lower else { return (lower + upper) / 2 }
            return min(max(value, lower + half), upper - half)
        }
        return CGPoint(
            x: clamp(proposed.x, half: boxSize.width / 2, from: safe.minX, to: safe.maxX),
            y: clamp(proposed.y, half: boxSize.height / 2, from: safe.minY, to: safe.maxY)
        )
    }

    /// Where a box of `boxSize` points whose stored centre is `center` (a
    /// fraction of the card) is drawn, with nothing moving it.
    static func drawnCenter(of center: CGPoint, boxSize: CGSize, canvas: CGSize) -> CGPoint {
        clampedCenter(
            CGPoint(x: center.x * canvas.width, y: center.y * canvas.height),
            boxSize: boxSize,
            canvas: canvas
        )
    }

    /// Where a box of `boxSize` points whose stored centre is `center` (a
    /// fraction of the card) is drawn after a drag of `translation`: on the
    /// card, clear of the wordmark, and on any line it came close to.
    ///
    /// The drag starts from where the box is *drawn* — the stored centre
    /// clamped at the box's size now — not from the stored centre itself,
    /// which a box held against a margin never reaches. Starting from there
    /// would leave the box stuck at the edge until the finger had covered
    /// the gap. At rest nothing snaps, so the editor draws exactly what
    /// ``WalkSharePlacedBox`` exports.
    ///
    /// - Parameter others: the other boxes on the card, as drawn, which this
    ///   one lines up with: edge to the same edge, middle to middle.
    static func target(
        center: CGPoint,
        translation: CGSize,
        boxSize: CGSize,
        canvas: CGSize,
        others: [CGRect] = []
    ) -> WalkShareTarget {
        let drawn = drawnCenter(of: center, boxSize: boxSize, canvas: canvas)
        guard translation != .zero, canvas.width > 0, canvas.height > 0 else {
            return WalkShareTarget(center: drawn, guides: .empty, stored: center)
        }
        let safe = safeFrame(on: canvas)
        let across = snapped(
            drawn.x + translation.width,
            half: boxSize.width / 2,
            from: safe.minX,
            to: safe.maxX,
            middle: canvas.width / 2,
            others: others.map { ($0.minX, $0.midX, $0.maxX) }
        )
        let down = snapped(
            drawn.y + translation.height,
            half: boxSize.height / 2,
            from: safe.minY,
            to: safe.maxY,
            middle: canvas.height / 2,
            others: others.map { ($0.minY, $0.midY, $0.maxY) }
        )
        return WalkShareTarget(
            center: CGPoint(x: across.center, y: down.center),
            guides: WalkShareGuides(vertical: across.guide, horizontal: down.guide),
            stored: CGPoint(
                x: across.held ?? across.center / canvas.width,
                y: down.held ?? down.center / canvas.height
            )
        )
    }

    /// One axis of ``target(center:translation:boxSize:canvas:others:)``.
    ///
    /// - Returns: the centre on this axis, the line it sits on if any, and
    ///   0 or 1 when that line is a margin, which is what is stored for it.
    private static func snapped(
        _ proposed: CGFloat,
        half: CGFloat,
        from lower: CGFloat,
        to upper: CGFloat,
        middle: CGFloat,
        others: [(lower: CGFloat, middle: CGFloat, upper: CGFloat)]
    ) -> (center: CGFloat, guide: CGFloat?, held: CGFloat?) {
        // A box with no room to move has nothing to line up.
        guard half * 2 < upper - lower else { return ((lower + upper) / 2, nil, nil) }
        let first = lower + half
        let last = upper - half
        // Dragged to a margin or past it: stopped there, and held against it.
        if proposed <= first { return (first, lower, 0) }
        if proposed >= last { return (last, upper, 1) }
        var lines: [(center: CGFloat, guide: CGFloat, held: CGFloat?)] = [
            (first, lower, 0),
            (last, upper, 1),
            (middle, middle, nil),
        ]
        for other in others {
            lines.append((other.lower + half, other.lower, nil))
            lines.append((other.middle, other.middle, nil))
            lines.append((other.upper - half, other.upper, nil))
        }
        let reachable = lines.filter { $0.center >= first && $0.center <= last }
        // The nearest line within reach; the first listed wins a tie, which
        // puts the card's own lines ahead of another box's.
        if let line = reachable.min(by: { abs($0.center - proposed) < abs($1.center - proposed) }),
           abs(line.center - proposed) <= snapDistance {
            return (line.center, line.guide, line.held)
        }
        return (proposed, nil, nil)
    }

    /// Where the bar of a selected box's options goes: above the box, or
    /// under it when there is no room above, and over it when there is room
    /// for neither. Kept on the stage the card stands on, which is wider
    /// than a narrow card, and a little in from the stage's edges.
    ///
    /// - Parameters:
    ///   - box: the selected box as drawn, in the stage's points.
    ///   - stage: the room the card is centred in.
    static func controlsCenter(beside box: CGRect, barSize: CGSize, stage: CGSize) -> CGPoint {
        let gap = controlsGap
        let margin = controlsMargin
        let halfHeight = barSize.height / 2
        let above = box.minY - gap - halfHeight
        let below = box.maxY + gap + halfHeight
        let y: CGFloat = if above - halfHeight >= margin {
            above
        } else if below + halfHeight <= stage.height - margin {
            below
        } else {
            min(max(box.midY, halfHeight + margin), max(halfHeight + margin, stage.height - halfHeight - margin))
        }
        let halfWidth = barSize.width / 2
        let x = (halfWidth + margin) * 2 < stage.width
            ? min(max(box.midX, halfWidth + margin), stage.width - halfWidth - margin)
            : stage.width / 2
        return CGPoint(x: x, y: y)
    }

    /// The space between a selected box and the bar of its options.
    static let controlsGap: CGFloat = 12
    /// The space the bar keeps from the stage's edges.
    static let controlsMargin: CGFloat = 8
}

// MARK: - Arranged without a finger

/// One step of a box, or of the photograph, moved by an accessibility action
/// rather than dragged — VoiceOver has no finger to drag with.
nonisolated enum WalkShareStep: CaseIterable, Sendable {
    case down, left, right, up

    /// The way the step goes, in the card's coordinates, where y grows down.
    var direction: CGVector {
        switch self {
        case .up: CGVector(dx: 0, dy: -1)
        case .down: CGVector(dx: 0, dy: 1)
        case .left: CGVector(dx: -1, dy: 0)
        case .right: CGVector(dx: 1, dy: 0)
        }
    }
}

nonisolated extension WalkShareLayout {
    /// How far one step carries a box, as a fraction of the card's shorter
    /// side: twenty steps across a phone held upright.
    static let stepFraction: CGFloat = 0.05
    /// How much one *Larger* or *Smaller* changes a box's scale, so that four
    /// of them cover most of ``WalkShareWidgetPlacement/scaleRange``.
    static let scaleStep: Double = 1.25

    /// Where a box of `boxSize` points whose stored centre is `center` (a
    /// fraction of the card) goes one `step` on. From where it is drawn, for
    /// the reason ``target(center:translation:boxSize:canvas:others:)`` drags
    /// from there, and stopped at the margin the way a drag is. Never
    /// snapped: a step smaller than the pull would leave the box stuck on a
    /// line, and *Center* is the way to the middle.
    static func stepped(
        center: CGPoint,
        _ step: WalkShareStep,
        boxSize: CGSize,
        canvas: CGSize
    ) -> CGPoint {
        let drawn = drawnCenter(of: center, boxSize: boxSize, canvas: canvas)
        let distance = min(canvas.width, canvas.height) * stepFraction
        let moved = CGPoint(
            x: drawn.x + step.direction.dx * distance,
            y: drawn.y + step.direction.dy * distance
        )
        return clampedCenter(moved, boxSize: boxSize, canvas: canvas)
    }

    /// The same box put on the card's vertical middle — a line a drag snaps
    /// to — at the height it is drawn at.
    static func centered(center: CGPoint, boxSize: CGSize, canvas: CGSize) -> CGPoint {
        let drawn = drawnCenter(of: center, boxSize: boxSize, canvas: canvas)
        return clampedCenter(CGPoint(x: canvas.width / 2, y: drawn.y), boxSize: boxSize, canvas: canvas)
    }

    /// Which ninth of the card a box drawn at `center` points is in, which is
    /// what VoiceOver reads back after a step: precise enough to arrange the
    /// boxes by, and a figure in points would mean nothing to a listener.
    static func region(of center: CGPoint, canvas: CGSize) -> WalkShareRegion {
        guard canvas.width > 0, canvas.height > 0 else { return .center }
        func third(_ value: CGFloat, of length: CGFloat) -> Int {
            min(max(Int(value / length * 3), 0), 2)
        }
        let usableHeight = canvas.height * (1 - wordmarkBand)
        let row = third(center.y, of: usableHeight)
        let column = third(center.x, of: canvas.width)
        return WalkShareRegion.grid[row][column]
    }
}

/// A ninth of the share card, as VoiceOver says where a box is.
nonisolated enum WalkShareRegion: CaseIterable, Sendable {
    case bottom, bottomLeft, bottomRight, center, left, right, top, topLeft, topRight

    /// Row by row, top first.
    static let grid: [[Self]] = [
        [.topLeft, .top, .topRight],
        [.left, .center, .right],
        [.bottomLeft, .bottom, .bottomRight],
    ]

    var spoken: String {
        switch self {
        case .topLeft: String(localized: "Top left")
        case .top: String(localized: "Top")
        case .topRight: String(localized: "Top right")
        case .left: String(localized: "Left")
        case .center: String(localized: "Center")
        case .right: String(localized: "Right")
        case .bottomLeft: String(localized: "Bottom left")
        case .bottom: String(localized: "Bottom")
        case .bottomRight: String(localized: "Bottom right")
        }
    }
}
