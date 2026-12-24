//
//  WalkShareLayout+Placement.swift
//  OpenHikes
//
//  The rules that keep a share card's boxes on the card and line them up.
//
//  A box held against a margin is stored as 0 or 1 on that axis rather than
//  as the center it was drawn at, so it stays against the margin when its
//  size changes. The clamp draws it there.
//

import CoreGraphics
import Foundation
import OpenHikesShared

/// The lines a dragged box is sitting on, in the card's points.
nonisolated struct WalkShareGuides: Equatable, Sendable {
    var vertical: CGFloat?
    var horizontal: CGFloat?

    static let empty = Self(vertical: nil, horizontal: nil)

    var isEmpty: Bool { vertical == nil && horizontal == nil }
}

nonisolated struct WalkShareTarget: Equatable, Sendable {
    /// As drawn, in the card's points.
    var center: CGPoint
    var guides: WalkShareGuides
    /// The center to store, as a fraction of the card, or 0 or 1 on an axis the
    /// box is held against a margin on.
    var stored: CGPoint
}

nonisolated extension WalkShareLayout {
    /// Inside the margins, and above the wordmark's band.
    static func safeFrame(on canvas: CGSize) -> CGRect {
        let margin = canvas.width * edgeMargin
        return CGRect(
            x: margin,
            y: margin,
            width: max(0, canvas.width - margin * 2),
            height: max(0, canvas.height * (1 - wordmarkBand) - margin)
        )
    }

    /// The center a box may have, nearest to `proposed`, in the card's points.
    /// A box too big to fit is centered on the room there is.
    static func clampedCenter(_ proposed: CGPoint, boxSize: CGSize, canvas: CGSize) -> CGPoint {
        let safe = safeFrame(on: canvas)
        func clamp(_ value: CGFloat, half: CGFloat, from lower: CGFloat, to upper: CGFloat) -> CGFloat {
            // `<` and not `<=`: rounding can put the ends of a box as wide as the
            // room past each other, and a range traps on that.
            guard half * 2 < upper - lower else { return (lower + upper) / 2 }
            return value.clamped(to: (lower + half)...(upper - half))
        }
        return CGPoint(
            x: clamp(proposed.x, half: boxSize.width / 2, from: safe.minX, to: safe.maxX),
            y: clamp(proposed.y, half: boxSize.height / 2, from: safe.minY, to: safe.maxY)
        )
    }

    /// Where a box whose stored center is `center`, a fraction of the card, is
    /// drawn with nothing moving it.
    static func drawnCenter(of center: CGPoint, boxSize: CGSize, canvas: CGSize) -> CGPoint {
        clampedCenter(
            CGPoint(x: center.x * canvas.width, y: center.y * canvas.height),
            boxSize: boxSize,
            canvas: canvas
        )
    }

    /// Where a box is drawn after a drag of `translation`: on the card, clear
    /// of the wordmark, and on any line it came close to.
    ///
    /// The drag starts from where the box is *drawn*, not from its stored
    /// center: a box held against a margin never reaches that, and would stick
    /// at the edge until the finger had covered the gap. At rest nothing snaps,
    /// so the editor draws what ``WalkSharePlacedBox`` exports.
    ///
    /// An axis with no room to move on keeps what it had stored, so a box made
    /// smaller again is back there.
    ///
    /// - Parameter others: the other boxes on the card, as drawn.
    static func target(
        center: CGPoint,
        translation: CGSize,
        boxSize: CGSize,
        canvas: CGSize,
        others: [CGRect] = []
    ) -> WalkShareTarget {
        var moved = WalkShareTarget(
            center: drawnCenter(of: center, boxSize: boxSize, canvas: canvas),
            guides: .empty,
            stored: center
        )
        guard translation != .zero, canvas.width > 0, canvas.height > 0 else { return moved }
        let safe = safeFrame(on: canvas)
        if hasRoom(for: boxSize.width, in: safe.width) {
            let across = snapped(
                moved.center.x + translation.width,
                half: boxSize.width / 2,
                from: safe.minX,
                to: safe.maxX,
                middle: canvas.width / 2,
                others: others.map { ($0.minX, $0.midX, $0.maxX) }
            )
            moved.center.x = across.center
            moved.guides.vertical = across.guide
            moved.stored.x = across.held ?? across.center / canvas.width
        }
        if hasRoom(for: boxSize.height, in: safe.height) {
            let down = snapped(
                moved.center.y + translation.height,
                half: boxSize.height / 2,
                from: safe.minY,
                to: safe.maxY,
                middle: canvas.height / 2,
                others: others.map { ($0.minY, $0.midY, $0.maxY) }
            )
            moved.center.y = down.center
            moved.guides.horizontal = down.guide
            moved.stored.y = down.held ?? down.center / canvas.height
        }
        return moved
    }

    /// A box that has been resized to `boxSize`. It is stored where it is drawn,
    /// pulled back onto the card where it grew past a margin. An axis held
    /// against a margin keeps that, which holds at any size, and one with no
    /// room to move on keeps what it had stored, as in a drag.
    static func resized(center: CGPoint, boxSize: CGSize, canvas: CGSize) -> WalkShareTarget {
        var resized = target(center: center, translation: .zero, boxSize: boxSize, canvas: canvas)
        let safe = safeFrame(on: canvas)
        if center.x > 0, center.x < 1, hasRoom(for: boxSize.width, in: safe.width) {
            resized.stored.x = resized.center.x / canvas.width
        }
        if center.y > 0, center.y < 1, hasRoom(for: boxSize.height, in: safe.height) {
            resized.stored.y = resized.center.y / canvas.height
        }
        return resized
    }

    /// Whether a box `length` long can be moved in `room`. Less than a point is
    /// no room: a box as wide as the card can measure a hair under it, and the
    /// sideways drift of a drag straight up would take it to the other margin.
    private static func hasRoom(for length: CGFloat, in room: CGFloat) -> Bool {
        room - length >= 1
    }

    /// One axis of ``target(center:translation:boxSize:canvas:others:)``, for a
    /// box with room to move on it.
    ///
    /// - Returns: the center, the line it sits on if any, and 0 or 1 to store
    ///   when that line is a margin.
    private static func snapped(
        _ proposed: CGFloat,
        half: CGFloat,
        from lower: CGFloat,
        to upper: CGFloat,
        middle: CGFloat,
        others: [(lower: CGFloat, middle: CGFloat, upper: CGFloat)]
    ) -> (center: CGFloat, guide: CGFloat?, held: CGFloat?) {
        let first = lower + half
        let last = upper - half
        // Dragged to a margin or past it: held against it.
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
        // The first listed wins a tie, which puts the card's own lines ahead of
        // another box's.
        if let line = reachable.min(by: { abs($0.center - proposed) < abs($1.center - proposed) }),
           abs(line.center - proposed) <= snapDistance {
            return (line.center, line.guide, line.held)
        }
        return (proposed, nil, nil)
    }

    /// Where the bar of a selected box's options goes, in the stage's points:
    /// above the box, under it when there is no room above, and over it when
    /// there is room for neither.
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
            box.midY.clamped(
                to: (halfHeight + margin)...max(halfHeight + margin, stage.height - halfHeight - margin)
            )
        }
        let halfWidth = barSize.width / 2
        let x = (halfWidth + margin) * 2 < stage.width
            ? min(max(box.midX, halfWidth + margin), stage.width - halfWidth - margin)
            : stage.width / 2
        return CGPoint(x: x, y: y)
    }

    static let controlsGap: CGFloat = 12
    static let controlsMargin: CGFloat = 8
}

// MARK: - Arranged without a finger

/// One step of a box, or of the photograph, moved by an accessibility action:
/// VoiceOver has no finger to drag with.
nonisolated enum WalkShareStep: CaseIterable, Sendable {
    case down, left, right, up

    /// In the card's coordinates, where y grows down.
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
    /// As a fraction of the card's shorter side.
    static let stepFraction: CGFloat = 0.05
    /// How much one *Larger* or *Smaller* changes a box's scale: four of them
    /// cover most of ``WalkShareWidgetPlacement/scaleRange``.
    static let scaleStep: Double = 1.25

    /// A step that ends this near a margin, in points, has come to it: rounding
    /// can leave a box stepped away from a margin and back a hair short of it.
    private static let stepTolerance: CGFloat = 0.01

    /// A box one `step` on, from where it is drawn. Never snapped: a step
    /// smaller than the pull would leave it stuck on a line. A step that comes
    /// to a margin holds the box against it, and the other axis keeps what it
    /// stored.
    static func stepped(
        center: CGPoint,
        _ step: WalkShareStep,
        boxSize: CGSize,
        canvas: CGSize
    ) -> WalkShareTarget {
        var stored = center
        let distance = min(canvas.width, canvas.height) * stepFraction
        if distance > 0 {
            let way = step.direction.dx + step.direction.dy
            let margin = max(0, way)
            let drawn = drawnCenter(of: center, boxSize: boxSize, canvas: canvas)
            let held = drawnCenter(of: CGPoint(x: margin, y: margin), boxSize: boxSize, canvas: canvas)
            func moved(from start: CGFloat, toward end: CGFloat, along length: CGFloat) -> CGFloat {
                abs(end - start) <= distance + stepTolerance ? margin : (start + way * distance) / length
            }
            switch step {
            case .left, .right: stored.x = moved(from: drawn.x, toward: held.x, along: canvas.width)
            case .down, .up: stored.y = moved(from: drawn.y, toward: held.y, along: canvas.height)
            }
        }
        return target(center: stored, translation: .zero, boxSize: boxSize, canvas: canvas)
    }

    /// The same box put on the card's vertical middle, at the height it is
    /// drawn at.
    static func centered(center: CGPoint, boxSize: CGSize, canvas: CGSize) -> WalkShareTarget {
        target(center: CGPoint(x: 0.5, y: center.y), translation: .zero, boxSize: boxSize, canvas: canvas)
    }

    /// Which ninth of the card a box drawn at `center` points is in, for
    /// VoiceOver to read back after a step.
    static func region(of center: CGPoint, canvas: CGSize) -> WalkShareRegion {
        guard canvas.width > 0, canvas.height > 0 else { return .center }
        func third(_ value: CGFloat, of length: CGFloat) -> Int {
            Int(value / length * 3).clamped(to: 0...2)
        }
        let usableHeight = canvas.height * (1 - wordmarkBand)
        let row = third(center.y, of: usableHeight)
        let column = third(center.x, of: canvas.width)
        return WalkShareRegion.grid[row][column]
    }
}

nonisolated enum WalkShareRegion: Sendable {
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
