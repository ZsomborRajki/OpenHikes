//
//  VectorTileContourFigures.swift
//  OpenHikes
//
//  The heights written along a map's lines of equal height, as a hiking
//  map has them: "780" set along the line it is the height of, small, in
//  the lines' brown, with a halo that breaks the line under it.
//
//  The figure is the height the line was traced at (``ReliefContours/Run``),
//  in metres and with no unit, whatever the reader measures in: the lines
//  are every ten, twenty, fifty or a hundred metres, and a line at 780 m
//  is no round number of feet.
//
//  ## Where a figure stands
//
//  A tile sees only its own stretch of a line, so nothing here is measured
//  along one. Each tile of every other one, as the squares of one color on
//  a chessboard, has one mark, scattered about its middle by its own place
//  in the world (``mark(of:in:)``), and the line that passes nearest the
//  mark carries its height where it passes, if it passes within half a
//  tile (``farthest``). So a figure is always whole inside one tile, no
//  two tiles place the same one, and the map carries about one to every
//  two tiles wherever the ground has lines, however steep it is: on a
//  slope whose lines are a few pixels apart a figure on each would hide
//  the slope.
//
//  The heavier lines are the ones to read a height off, so from
//  ``indexZ`` they alone carry figures. From ``everyLineZ`` every line
//  may, because on gentle ground a tile can be crossed by two or three
//  lines and none of them heavy; a heavier line still has the figure
//  where it passes not much further from the mark than a plain one
//  (``indexLead``).
//
//  A figure reads left to right whichever way its line runs, follows the
//  line's bends as a street's name does, and gives way where it would
//  bend more: it slides along its line (``reach``), and then the next
//  nearest line is tried. It is placed after every name and icon of the
//  tile and clear of them all, so no figure takes a name's room, and only
//  on open ground (``VectorTileGroundCover``): never on a road, a house or
//  water.
//

import Algorithms
import CoreGraphics
import CoreText
import Foundation

nonisolated enum VectorTileContourFigures {
    // swiftlint:disable no_magic_numbers
    /// The first zoom the heavier lines carry their heights at.
    static let indexZ = 13
    /// The first zoom every line may carry its height at.
    static let everyLineZ = 16
    /// How much further from the mark a heavier line may pass than a plain
    /// one and still be the line that carries the figure, in the pixels of
    /// a 256-pixel tile.
    static let indexLead: CGFloat = 32
    /// How far from its mark a line may pass and still carry the tile's
    /// figure, in the pixels of a 256-pixel tile: half a tile. A line
    /// further off is left to the tiles it passes nearer, so two tiles
    /// that meet at a corner do not each write a line's height beside it.
    static let farthest: CGFloat = 128
    /// How far along its line a figure may slide from where the line
    /// passes nearest the mark, in the pixels of a 256-pixel tile.
    static let reach: CGFloat = 48
    /// The most lines tried for one mark, nearest first.
    static let mostTried = 8
    /// The share of a tile's side, about its middle, that its mark is
    /// scattered over.
    static let markShare: CGFloat = 0.5

    /// The figures' size, in the pixels of a 256-pixel tile: a path's
    /// name's smallest, a size larger once the tile is a hillside.
    static let size = ZoomCurve([(indexZ, 8), (everyLineZ, 8), (VectorTileStyle.z17, 9)])
    /// The lines' brown, darker: a figure is read where a line is only seen.
    static let ink = VectorTileStyle.color("#735237")
    /// A halo narrower than a name's, which would blot out the lines either
    /// side of the figure's own on a steep slope.
    static let haloWidth: CGFloat = 1.2
    // swiftlint:enable no_magic_numbers

    /// A line that may carry its height, in the picture's pixels.
    struct Line: Equatable {
        /// The height as it is written.
        let figure: String
        let isIndex: Bool
        /// A closed line's first point again as its last.
        let points: [CGPoint]
    }

    /// The lines among `runs` that may carry their heights on `tile`, moved
    /// by `placed` from the heights' samples to the picture's pixels: the
    /// heavier ones from ``indexZ``, every line from ``everyLineZ``, and
    /// none below, nor on a tile that has no mark to try a figure at.
    static func lines(_ runs: [ReliefContours.Run], on tile: VectorTileAddress, placed: CGAffineTransform) -> [Line] {
        guard tile.z >= indexZ, isMarked(tile) else { return [] }
        return runs.lazy.filter { $0.isIndex || tile.z >= everyLineZ }.map { run in
            let points = run.points.map { $0.applying(placed) }
            return Line(
                figure: figure(of: run.height),
                isIndex: run.isIndex,
                points: run.isClosed ? points + points.prefix(1) : points
            )
        }
    }

    /// A height as it is written along its line: whole metres, in the
    /// digits every map of the app's languages uses, with nothing between
    /// the thousands, which a figure four digits long does not need.
    static func figure(of height: Double) -> String {
        String(Int(height.rounded()))
    }

    /// Where the tile `tile`, `bounds` on its picture, tries its figure, or
    /// `nil` for a tile that carries none: every other tile has a mark, so
    /// no two tiles side by side each carry a figure, and it is scattered
    /// over the middle of the tile by the tile's place in the world alone,
    /// so the figures stand in no rows and a tile drawn again has its own
    /// where it was.
    static func mark(of tile: VectorTileAddress, in bounds: CGRect) -> CGPoint? {
        guard isMarked(tile) else { return nil }
        let scatter = scatter(of: tile)
        let inset = (1 - markShare) / 2
        return CGPoint(
            x: bounds.minX + bounds.width * (inset + markShare * scatter.across),
            y: bounds.minY + bounds.height * (inset + markShare * scatter.down)
        )
    }

    /// Whether `tile` is one of those that carry a figure: every other
    /// one, across and down.
    static func isMarked(_ tile: VectorTileAddress) -> Bool {
        (tile.x + tile.y).isMultiple(of: 2)
    }

    // swiftlint:disable no_magic_numbers
    /// Two shares of one, 0 up to 1, that a tile's place in the world
    /// gives it and no neighbor shares: its zoom, column and row stirred
    /// together (SplitMix64's last step), which is the same at every
    /// launch where a `Hasher` is not.
    static func scatter(of tile: VectorTileAddress) -> (across: CGFloat, down: CGFloat) {
        var bits = UInt64(truncatingIfNeeded: tile.z) << 58
            ^ UInt64(truncatingIfNeeded: tile.x) << 29
            ^ UInt64(truncatingIfNeeded: tile.y)
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        bits ^= bits >> 31
        let share = { (bits: UInt64) in CGFloat(bits & 0xFF_FFFF) / CGFloat(0x100_0000) }
        return (share(bits), share(bits >> 24))
    }
    // swiftlint:enable no_magic_numbers

    /// Where `points` pass nearest `mark`: how far along them, and how far
    /// from it.
    static func nearest(to mark: CGPoint, along points: [CGPoint]) -> (along: CGFloat, away: CGFloat)? {
        var best: (along: CGFloat, away: CGFloat)?
        var covered: CGFloat = 0
        for (from, to) in points.adjacentPairs() {
            let side = CGVector(dx: to.x - from.x, dy: to.y - from.y)
            let length = hypot(side.dx, side.dy)
            defer { covered += length }
            guard length > 0 else { continue }
            let share = min(max(((mark.x - from.x) * side.dx + (mark.y - from.y) * side.dy) / (length * length), 0), 1)
            let away = hypot(from.x + side.dx * share - mark.x, from.y + side.dy * share - mark.y)
            if away < best?.away ?? .infinity {
                best = (covered + share * length, away)
            }
        }
        return best
    }
}

// MARK: - Placing and drawing

nonisolated extension VectorTileContourFigures {
    /// The figure placed on one tile, or none.
    struct Layout {
        private var figures: [VectorTileLineLabels.SetName] = []
        /// The line each stands along.
        private(set) var placed: [Line] = []
        /// Where each of their letters stands, in the picture's pixels.
        private(set) var frames: [CGRect] = []

        /// The tile's figure, on the line of `lines` that passes nearest
        /// the tile's mark and has room for it: inside the tile, clear of
        /// everything that took room before it, and on open ground, with
        /// `unit` pixels for each pixel of the style's tile.
        /// - Parameter cover: what covers the tile's ground, asked for
        ///   once, and only when a figure has found its room.
        init(
            _ lines: [Line],
            target: VectorTileAddress,
            unit: CGFloat,
            room: inout VectorTilePoints.Room,
            fonts: inout LabelFonts,
            cover: () -> VectorTileGroundCover? = { nil }
        ) {
            guard !lines.isEmpty, let mark = mark(of: target, in: room.bounds) else { return }
            let spacing = VectorTileLabelStyle.spacing * unit
            var ground: VectorTileGroundCover?
            var isGroundRead = false
            func isOpenGround(_ boxes: [CGRect]) -> Bool {
                if !isGroundRead {
                    ground = cover()
                    isGroundRead = true
                }
                guard let ground else { return true }
                return !boxes.contains { ground.covers($0.insetBy(dx: -spacing, dy: -spacing)) }
            }
            let font = fonts.font(size: size.value(at: target.z) * unit, face: .regular)
            let inner = room.bounds.insetBy(dx: spacing, dy: spacing)
            for candidate in Self.candidates(among: lines, for: mark, unit: unit) {
                let line = lines[candidate.line]
                let text = VectorTileLineLabels.SetText(
                    line.figure,
                    font: font,
                    color: ink,
                    unit: unit,
                    palette: fonts.palette,
                    haloWidth: haloWidth
                )
                let forward = MeasuredPath(line.points)
                let backward = MeasuredPath(line.points.reversed())
                let step = max(text.width / 2, spacing)
                for slide in VectorTileLineLabels.slides(by: step, upTo: reach * unit) {
                    let letters = VectorTileLineLabels.letters(
                        along: forward,
                        reversed: backward,
                        advances: text.advances,
                        centeredAt: candidate.along + slide,
                        maximumBend: VectorTileLabelStyle.lineNameBend
                    )
                    let boxes = text.boxes(for: letters)
                    guard !boxes.isEmpty,
                          boxes.allSatisfy({ inner.contains($0) }),
                          boxes.allSatisfy({ room.isFree($0.insetBy(dx: -spacing, dy: -spacing)) }),
                          isOpenGround(boxes)
                    else { continue }
                    for box in boxes { room.take(box) }
                    figures.append(VectorTileLineLabels.SetName(text: text, letters: letters))
                    placed.append(line)
                    frames += boxes
                    return
                }
            }
        }

        func draw(into context: CGContext) {
            context.saveGState()
            context.setLineJoin(.round)
            for figure in figures { figure.draw(into: context, halo: true) }
            for figure in figures { figure.draw(into: context, halo: false) }
            context.restoreGState()
        }

        /// One line's claim to the mark: which line, and where along it.
        private struct Candidate {
            let line: Int
            let along: CGFloat
            /// How far from the mark it passes, less a heavier line's lead.
            let rank: CGFloat
        }

        /// The lines that pass within ``farthest`` of `mark`, the nearest
        /// first with a heavier line ahead by ``indexLead``, and no more
        /// than ``mostTried`` of them. Two as near as each other keep the
        /// order they were handed over in, so the same tile settles it
        /// alike at every drawing.
        private static func candidates(among lines: [Line], for mark: CGPoint, unit: CGFloat) -> [Candidate] {
            let candidates = lines.indexed().compactMap { index, line -> Candidate? in
                guard let nearest = nearest(to: mark, along: line.points),
                      nearest.away <= farthest * unit
                else { return nil }
                return Candidate(
                    line: index,
                    along: nearest.along,
                    rank: nearest.away - (line.isIndex ? indexLead * unit : 0)
                )
            }
            return Array(candidates.sorted { ($0.rank, $0.line) < ($1.rank, $1.line) }.prefix(mostTried))
        }
    }
}
