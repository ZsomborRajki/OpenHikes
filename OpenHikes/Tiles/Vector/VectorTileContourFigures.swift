//
//  VectorTileContourFigures.swift
//  OpenHikes
//
//  The heights written along a map's contour lines: "780", small, in the lines'
//  brown, with a halo that breaks the line under it. The figure is the height
//  the line was traced at (``ReliefContours/Run``), never read back off the
//  ground.
//
//  A tile sees only its own stretch of a line, so nothing here is measured
//  along one. Every other tile has one mark (``mark(of:in:)``), and the line
//  that passes nearest it carries its height there. So a figure is whole inside
//  one tile, no two tiles write the same one, and however steep the ground
//  there is about one to every two tiles.
//

import Algorithms
import CoreGraphics
import CoreText
import Foundation

nonisolated enum VectorTileContourFigures {
    // swiftlint:disable no_magic_numbers
    static let indexZ = 13
    /// The first zoom every line may carry its height at: gentle ground can
    /// cross a tile with two or three lines and none of them heavy.
    static let everyLineZ = 16
    /// How much further from the mark a heavier line may pass and still carry
    /// the figure, in the pixels of a 256-pixel tile.
    static let indexLead: CGFloat = 32
    /// How far from its mark a line may pass and still carry the figure, in the
    /// pixels of a 256-pixel tile. It keeps two tiles' figures apart only
    /// mostly: marked tiles that meet at a corner, both marks scattered toward
    /// it, can each write the height of a line that bends round between them.
    static let farthest: CGFloat = 128
    /// How far along its line a figure may slide from the place nearest the
    /// mark, in the pixels of a 256-pixel tile.
    static let reach: CGFloat = 48
    /// The most lines tried for one mark, nearest first.
    static let mostTried = 8
    /// The share of a tile's side, about its middle, its mark is scattered
    /// over.
    static let markShare: CGFloat = 0.5

    /// The figures' size, in the pixels of a 256-pixel tile.
    static let size = ZoomCurve([(indexZ, 8), (everyLineZ, 8), (VectorTileStyle.z17, 9)])
    /// The lines' brown, darker: a figure is read where a line is only seen.
    static let ink = VectorTileStyle.color("#735237")
    /// Narrower than a name's, which would blot out the lines either side of
    /// the figure's own on a steep slope.
    static let haloWidth: CGFloat = 1.2
    // swiftlint:enable no_magic_numbers

    struct Line: Equatable {
        let figure: String
        let isIndex: Bool
        /// A closed line's first point again as its last.
        let points: [CGPoint]

        var isClosed: Bool { points.count > 2 && points.first == points.last }
    }

    /// The lines among `runs` that may carry their heights on `tile`, moved by
    /// `placed` from the heights' samples to the picture's pixels. None on a
    /// tile that has no mark.
    static func lines(
        _ runs: [ReliefContours.Run],
        on tile: VectorTileAddress,
        placed: CGAffineTransform,
        in unit: ReliefContours.Unit = .meters
    ) -> [Line] {
        guard tile.z >= indexZ, isMarked(tile) else { return [] }
        return runs.lazy.filter { $0.isIndex || tile.z >= everyLineZ }.map { run in
            let points = run.points.map { $0.applying(placed) }
            return Line(
                figure: figure(of: run.height, in: unit),
                isIndex: run.isIndex,
                points: run.isClosed ? points + points.prefix(1) : points
            )
        }
    }

    /// A height of `height` metres as it is written: whole metres or feet, in
    /// the digits every map of the app's languages uses, nothing between the
    /// thousands.
    static func figure(of height: Double, in unit: ReliefContours.Unit = .meters) -> String {
        String(Int((height / unit.meters).rounded()))
    }

    /// Where `tile` tries its figure, or `nil` for a tile that carries none.
    /// Scattered by the tile's place in the world alone, so the figures stand
    /// in no rows and a tile drawn again has its own where it was.
    static func mark(of tile: VectorTileAddress, in bounds: CGRect) -> CGPoint? {
        guard isMarked(tile) else { return nil }
        let scatter = scatter(of: tile)
        let inset = (1 - markShare) / 2
        return CGPoint(
            x: bounds.minX + bounds.width * (inset + markShare * scatter.across),
            y: bounds.minY + bounds.height * (inset + markShare * scatter.down)
        )
    }

    /// Whether `tile` carries a figure: every other one, across and down.
    static func isMarked(_ tile: VectorTileAddress) -> Bool {
        (tile.x + tile.y).isMultiple(of: 2)
    }

    /// Two shares of one, 0 up to 1, by a tile's place in the world. Not a
    /// `Hasher`'s, which differs at every launch.
    static func scatter(of tile: VectorTileAddress) -> (across: CGFloat, down: CGFloat) {
        let bits = stirred(seed(of: tile))
        let whole: UInt64 = 1 << shareBits
        let share = { (bits: UInt64) in CGFloat(bits & (whole - 1)) / CGFloat(whole) }
        return (share(bits), share(bits >> shareBits))
    }

    // swiftlint:disable no_magic_numbers
    /// Bits for a column or a row: every tile to zoom 29.
    static let coordinateBits = 29
    static let shareBits = 24
    // swiftlint:enable no_magic_numbers

    /// A tile's address in one word: the zoom in the top six bits, then the
    /// column, then the row.
    static func seed(of tile: VectorTileAddress) -> UInt64 {
        UInt64(truncatingIfNeeded: tile.z) << (2 * coordinateBits)
            | UInt64(truncatingIfNeeded: tile.x) << coordinateBits
            | UInt64(truncatingIfNeeded: tile.y)
    }

    // swiftlint:disable no_magic_numbers
    /// SplitMix64's finalizer, its shifts and multipliers as published, so
    /// tiles side by side, whose seeds differ in a bit or two, land apart.
    static func stirred(_ bits: UInt64) -> UInt64 {
        var bits = bits
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        return bits ^ (bits >> 31)
    }
    // swiftlint:enable no_magic_numbers

    /// Where `points` pass nearest `mark`: how far along them, and how far from
    /// it.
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
        private(set) var placed: [Line] = []
        /// Where each of their letters stands, in the picture's pixels.
        private(set) var frames: [CGRect] = []

        /// The tile's figure, on the line that passes nearest its mark and has
        /// room for it: inside the tile, clear of everything that took room
        /// before it, and on open ground. `unit` is the pixels for each pixel
        /// of the style's tile.
        /// - Parameter cover: what covers the tile's ground, asked for once, and
        ///   only when a figure has found room. Without one no figure is written,
        ///   since nothing can say it would not stand on a road or a lake.
        init(
            _ lines: [Line],
            target: VectorTileAddress,
            unit: CGFloat,
            room: inout VectorTilePoints.Room,
            fonts: inout LabelFonts,
            cover: () -> VectorTileGroundCover?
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
                guard let ground else { return false }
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
                // A closed line's two ends are one place, which a figure may
                // stand across, so it is measured from the far side.
                let (points, along) = line.isClosed
                    ? opened(line.points, opposite: candidate.along)
                    : (line.points, candidate.along)
                let forward = MeasuredPath(points)
                let backward = MeasuredPath(points.reversed())
                let step = max(text.width / 2, spacing)
                for slide in VectorTileLineLabels.slides(by: step, upTo: reach * unit) {
                    let letters = VectorTileLineLabels.letters(
                        along: forward,
                        reversed: backward,
                        advances: text.advances,
                        centeredAt: along + slide,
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

        private struct Candidate {
            let line: Int
            let along: CGFloat
            /// How far from the mark it passes, less a heavier line's lead.
            let rank: CGFloat
        }

        /// The lines that pass near enough to `mark`, best first, no more than
        /// ``mostTried``. A tie keeps the order they were handed over in, so a
        /// tile settles it alike at every drawing.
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
            return candidates.min(count: mostTried) { ($0.rank, $0.line) < ($1.rank, $1.line) }
        }
    }

    /// A closed line, begun again at the point furthest round from `along`, and
    /// how far along it `along` is then, about half its length. A figure set
    /// there never meets the ends.
    static func opened(_ points: [CGPoint], opposite along: CGFloat) -> (points: [CGPoint], along: CGFloat) {
        let measured = MeasuredPath(points)
        let length = measured.length
        guard length > 0 else { return (points, along) }
        var ring = Array(points.dropLast())
        let far = (along + length / 2).truncatingRemainder(dividingBy: length)
        let start = measured.distances.prefix(ring.count).partitioningIndex { $0 >= far } % ring.count
        ring.rotate(toStartAt: start)
        let moved = (along - measured.distances[start] + length).truncatingRemainder(dividingBy: length)
        return (ring + ring.prefix(1), moved)
    }
}
