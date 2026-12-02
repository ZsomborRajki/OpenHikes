//
//  VectorTileContourFiguresTests.swift
//  OpenHikesTests
//
//  The heights written along a relief map's lines: which lines may carry
//  one at which zoom, which line gets a tile's figure, and what it gives
//  way to. The lines are written straight onto a tile's picture, so a case
//  states where each runs. Where a tile tries its figure is
//  `VectorTileContourMarkTests`, and the drawing of a whole tile with its
//  figure `VectorTileContourDrawingTests`.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Vector tile contour figures")
struct VectorTileContourFiguresTests {
    private typealias Figures = VectorTileContourFigures

    private static let side = CGFloat(VectorTileRasterizer.pixelSize)
    private static let frame = CGRect(x: 0, y: 0, width: side, height: side)
    private static let unit = side / VectorTileRasterizer.styleTileSize
    /// A tile that has a mark, deep enough for every line to carry a figure.
    private static let tile = VectorTileAddress(z: 16, x: 35_566, y: 23_004)

    /// A line straight across the picture, `below` pixels under the tile's
    /// mark.
    private static func line(_ figure: String, below: CGFloat, isIndex: Bool = false) throws -> Figures.Line {
        let mark = try #require(Figures.mark(of: tile, in: frame))
        return Figures.Line(
            figure: figure,
            isIndex: isIndex,
            points: [CGPoint(x: -20, y: mark.y + below), CGPoint(x: side + 20, y: mark.y + below)]
        )
    }

    private static func layout(
        _ lines: [Figures.Line],
        on tile: VectorTileAddress = tile,
        taken: [CGRect] = [],
        cover: () -> VectorTileGroundCover? = { open }
    ) -> Figures.Layout {
        var room = VectorTilePoints.Room(bounds: frame, taken: taken)
        var fonts = LabelFonts(language: "en")
        return Figures.Layout(lines, target: tile, unit: unit, room: &room, fonts: &fonts, cover: cover)
    }

    /// The box around a placed figure's letters.
    private static func box(of layout: Figures.Layout) throws -> CGRect {
        let first = try #require(layout.frames.first)
        return layout.frames.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Ground nothing covers.
    private static let open = cover(rows: 0..<0)

    /// Ground covered between two rows of the picture, and open elsewhere.
    private static func cover(rows: Range<Int>) -> VectorTileGroundCover {
        let pixels = VectorTileRasterizer.pixelSize
        var coverage = [UInt8](repeating: 0, count: pixels * pixels)
        for row in rows {
            for column in 0..<pixels { coverage[row * pixels + column] = .max }
        }
        return VectorTileGroundCover(side: pixels, coverage: coverage)
    }

    /// Ground covered everywhere but the pixels whose middles are inside
    /// `open`.
    private static func cover(except open: CGRect) -> VectorTileGroundCover {
        let pixels = VectorTileRasterizer.pixelSize
        var coverage = [UInt8](repeating: .max, count: pixels * pixels)
        for row in 0..<pixels {
            for column in 0..<pixels where open.contains(CGPoint(x: Double(column) + 0.5, y: Double(row) + 0.5)) {
                coverage[row * pixels + column] = 0
            }
        }
        return VectorTileGroundCover(side: pixels, coverage: coverage)
    }

    // MARK: Which lines

    @Test("a height is written in whole metres, with no unit and nothing between its thousands")
    func figureIsTheHeight() {
        #expect(Figures.figure(of: 780) == "780")
        #expect(Figures.figure(of: 1200) == "1200")
        #expect(Figures.figure(of: 0) == "0")
        #expect(Figures.figure(of: -50) == "-50", "below the sea")
    }

    @Test("the heavier lines carry their heights from zoom 13, every line from zoom 16, and none below")
    func linesByZoom() {
        let runs = [
            ReliefContours.Run(height: 780, isIndex: false, points: [.zero, CGPoint(x: 4, y: 0)], isClosed: false),
            ReliefContours.Run(height: 800, isIndex: true, points: [.zero, CGPoint(x: 4, y: 0)], isClosed: false),
        ]
        func lines(atZoom zoom: Int, column: Int = 0) -> [Figures.Line] {
            Figures.lines(runs, on: VectorTileAddress(z: zoom, x: column, y: 0), placed: .identity)
        }

        #expect(lines(atZoom: 12).isEmpty)
        #expect(lines(atZoom: 13).map(\.figure) == ["800"])
        #expect(lines(atZoom: 15).map(\.figure) == ["800"])
        #expect(lines(atZoom: 16).map(\.figure) == ["780", "800"])
        #expect(lines(atZoom: 19).map(\.figure) == ["780", "800"])
        #expect(lines(atZoom: 16).map(\.isIndex) == [false, true])
        #expect(lines(atZoom: 16, column: 1).isEmpty, "a tile with no mark has no use for them")
    }

    @Test("a line is moved from the heights' samples to the picture, and a closed one comes back to its start")
    func linesArePlaced() {
        let ring = [CGPoint(x: 1, y: 1), CGPoint(x: 3, y: 1), CGPoint(x: 3, y: 3)]
        let runs = [
            ReliefContours.Run(height: 800, isIndex: true, points: ring, isClosed: true),
            ReliefContours.Run(height: 900, isIndex: true, points: ring, isClosed: false),
        ]
        let placed = CGAffineTransform(translationX: 10, y: 20).scaledBy(x: 2, y: 2)

        let lines = Figures.lines(runs, on: VectorTileAddress(z: 14, x: 0, y: 0), placed: placed)

        let moved = [CGPoint(x: 12, y: 22), CGPoint(x: 16, y: 22), CGPoint(x: 16, y: 26)]
        #expect(lines.map(\.points) == [moved + [moved[0]], moved])
    }

    @Test("a line passes nearest a mark at the foot of the mark's perpendicular, or at an end")
    func nearestPlace() throws {
        let bent = [.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)]

        let beside = try #require(Figures.nearest(to: CGPoint(x: 40, y: 30), along: bent))
        let pastTheBend = try #require(Figures.nearest(to: CGPoint(x: 130, y: 60), along: bent))
        let beyond = try #require(Figures.nearest(to: CGPoint(x: 100, y: 140), along: bent))

        for (found, along, away) in [(beside, 40.0, 30.0), (pastTheBend, 160, 30), (beyond, 200, 40)] {
            #expect(found.along.isApproximatelyEqual(to: along, absoluteTolerance: 1e-9))
            #expect(found.away.isApproximatelyEqual(to: away, absoluteTolerance: 1e-9))
        }
        #expect(Figures.nearest(to: .zero, along: [CGPoint(x: 5, y: 5)]) == nil, "a point is no line")
    }

    // MARK: Which line gets the figure

    @Test("the line that passes nearest the tile's mark carries its height, where it passes")
    func nearestLineCarriesTheFigure() throws {
        let mark = try #require(Figures.mark(of: Self.tile, in: Self.frame))
        let near = try Self.line("780", below: 12)
        let far = try Self.line("790", below: -60)

        let layout = Self.layout([far, near])

        #expect(layout.placed == [near])
        let box = try Self.box(of: layout)
        #expect(box.midX.isApproximatelyEqual(to: mark.x, absoluteTolerance: 1))
        #expect(box.midY.isApproximatelyEqual(to: mark.y + 12, absoluteTolerance: 1))
        #expect(layout.frames.count == 3, "a letter each")
    }

    @Test("a heavier line has the figure where it passes not much further off than a plain one, and no further")
    func heavierLineLeads() throws {
        let plain = try Self.line("780", below: 10)
        let lead = Figures.indexLead * Self.unit
        let within = try Self.line("800", below: 10 + lead - 4, isIndex: true)
        let beyond = try Self.line("800", below: 10 + lead + 4, isIndex: true)

        #expect(Self.layout([plain, within]).placed == [within])
        #expect(Self.layout([plain, beyond]).placed == [plain])
    }

    /// Two tiles that meet at a corner each see the end of a line that
    /// passes through it, and each would write its height there.
    @Test("a line that passes further from the mark than half a tile is left to the tiles it passes nearer")
    func farLineIsLeftToOtherTiles() throws {
        let limit = Figures.farthest * Self.unit
        let within = try Self.line("800", below: limit - 4, isIndex: true)
        let beyond = try Self.line("800", below: limit + 4, isIndex: true)

        #expect(Self.layout([within]).placed == [within])
        #expect(Self.layout([beyond]).placed.isEmpty)
        #expect(Figures.farthest == VectorTileRasterizer.styleTileSize / 2)
    }

    @Test("a tile with no mark carries no figure, whatever lines cross it")
    func unmarkedTileHasNone() throws {
        let beside = VectorTileAddress(z: Self.tile.z, x: Self.tile.x + 1, y: Self.tile.y)
        let lines = [try Self.line("780", below: 12)]

        #expect(Self.layout(lines, on: beside).placed.isEmpty)
        #expect(Self.layout([]).placed.isEmpty, "nor a tile with no lines")
    }

    @Test("a figure stands whole inside its tile, or not at all")
    func figureStaysInsideTheTile() throws {
        let mark = try #require(Figures.mark(of: Self.tile, in: Self.frame))
        let inner = Self.frame.insetBy(dx: 2 * Self.unit, dy: 2 * Self.unit)
        // A line that only reaches the tile's last few pixels has nowhere
        // inside it for three letters.
        let stub = Figures.Line(
            figure: "780",
            isIndex: true,
            points: [CGPoint(x: Self.side - 12, y: mark.y), CGPoint(x: Self.side + 40, y: mark.y)]
        )

        let layout = Self.layout([try Self.line("780", below: 12)])

        #expect(layout.frames.allSatisfy { inner.contains($0) })
        #expect(Self.layout([stub]).placed.isEmpty)
    }

    // MARK: What it gives way to

    @Test("a figure slides along its line clear of a name, and takes the next line where the name runs all along")
    func figureGivesWayToNames() throws {
        let mark = try #require(Figures.mark(of: Self.tile, in: Self.frame))
        let near = try Self.line("780", below: 12)
        let far = try Self.line("790", below: -60)
        let name = CGRect(x: mark.x - 30, y: mark.y, width: 60, height: 24)
        let alongTheLine = CGRect(x: 0, y: mark.y, width: Self.side, height: 24)

        let slid = Self.layout([near, far], taken: [name])
        let moved = Self.layout([near, far], taken: [alongTheLine])
        let crowded = Self.layout([near, far], taken: [Self.frame])

        #expect(slid.placed == [near])
        let box = try Self.box(of: slid)
        #expect(!box.insetBy(dx: -2 * Self.unit, dy: -2 * Self.unit).intersects(name))
        #expect(
            box.midX.isApproximatelyEqual(to: mark.x, absoluteTolerance: Figures.reach * Self.unit + 1),
            "no further than it may slide"
        )
        #expect(moved.placed == [far])
        #expect(crowded.placed.isEmpty)
    }

    @Test("a figure takes the room it stands in, so nothing placed after it stands over it")
    func figureTakesItsRoom() throws {
        var room = VectorTilePoints.Room(bounds: Self.frame, taken: [])
        var fonts = LabelFonts(language: "en")

        let layout = Figures.Layout(
            [try Self.line("780", below: 12)],
            target: Self.tile,
            unit: Self.unit,
            room: &room,
            fonts: &fonts,
            cover: { Self.open }
        )

        #expect(!layout.frames.isEmpty)
        #expect(room.taken == layout.frames)
    }

    /// The line turns a right angle where it passes nearest the mark. A
    /// figure centred there would read round the corner, so it slides
    /// along the line until all of it stands on one side.
    @Test("a figure is never set round a corner too sharp for it: it slides along its line to a straight stretch")
    func figureSlidesOffASharpCorner() throws {
        let mark = try #require(Figures.mark(of: Self.tile, in: Self.frame))
        let corner = CGPoint(x: mark.x, y: mark.y + 10)
        let turning = Figures.Line(figure: "780", isIndex: true, points: [
            CGPoint(x: -20, y: corner.y), corner, CGPoint(x: corner.x, y: Self.side + 20),
        ])

        let layout = Self.layout([turning])

        #expect(layout.placed == [turning])
        let box = try Self.box(of: layout)
        let isAlongTheTop = box.maxX <= corner.x + 1
        let isDownTheSide = box.minY >= corner.y - 1
        #expect(isAlongTheTop || isDownTheSide, "on one side of the corner or the other")
        #expect(hypot(box.midX - corner.x, box.midY - corner.y) <= Figures.reach * Self.unit)
    }

    /// A closed line's first point is its last, so measured from there the
    /// line has two ends in one place, however smoothly it runs on through
    /// it, and a figure that stood across that place would run off one.
    /// Room is left for the figure just where the line passes the mark, so
    /// it stands there or nowhere.
    @Test("a figure stands across the place a closed line begins and ends as anywhere else along it")
    func figureStandsAcrossAClosedLinesStart() throws {
        let mark = try #require(Figures.mark(of: Self.tile, in: Self.frame))
        // A ring whose top runs straight through the mark.
        let left = CGPoint(x: mark.x - 120, y: mark.y)
        let right = CGPoint(x: mark.x + 120, y: mark.y)
        let lowerRight = CGPoint(x: mark.x + 120, y: mark.y + 160)
        let lowerLeft = CGPoint(x: mark.x - 120, y: mark.y + 160)
        let begunElsewhere = Figures.Line(
            figure: "800",
            isIndex: true,
            points: [lowerRight, lowerLeft, left, mark, right, lowerRight]
        )
        let begunAtTheMark = Figures.Line(
            figure: "800",
            isIndex: true,
            points: [mark, right, lowerRight, lowerLeft, left, mark]
        )
        let place = try Self.box(of: Self.layout([begunElsewhere]))
        let cover = Self.cover(except: place.insetBy(dx: -2 * Self.unit - 1, dy: -2 * Self.unit - 1))

        #expect(place.midX.isApproximatelyEqual(to: mark.x, absoluteTolerance: 1), "where the line passes the mark")
        #expect(Self.layout([begunElsewhere]) { cover }.placed == [begunElsewhere])
        let across = Self.layout([begunAtTheMark]) { cover }
        #expect(across.placed == [begunAtTheMark])
        let box = try Self.box(of: across)
        #expect(box.midX.isApproximatelyEqual(to: place.midX, absoluteTolerance: 0.01))
        #expect(box.midY.isApproximatelyEqual(to: place.midY, absoluteTolerance: 0.01))
    }

    @Test("a closed line is begun again across from a place on it, which keeps its place and stands halfway round")
    func closedLineIsBegunAcrossFromAPlace() throws {
        // Thirty-six points ten degrees apart, the first again as the last.
        let ring = (0...36).map { step in
            let angle = Double(step % 36) * .pi / 18
            return CGPoint(x: 100 + 50 * cos(angle), y: 100 + 50 * sin(angle))
        }
        let measured = MeasuredPath(ring)
        let step = try #require(measured.distances.dropFirst().first)

        for along in stride(from: 0, through: measured.length, by: measured.length / 7) {
            let opened = Figures.opened(ring, opposite: along)
            let reopened = MeasuredPath(opened.points)
            let place = measured.point(at: along)
            let found = reopened.point(at: opened.along)

            #expect(opened.points.count == ring.count && opened.points.first == opened.points.last)
            #expect(reopened.length.isApproximatelyEqual(to: measured.length, absoluteTolerance: 1e-9))
            #expect(found.x.isApproximatelyEqual(to: place.x, absoluteTolerance: 1e-9), "at \(along)")
            #expect(found.y.isApproximatelyEqual(to: place.y, absoluteTolerance: 1e-9), "at \(along)")
            #expect(opened.along.isApproximatelyEqual(to: measured.length / 2, absoluteTolerance: step), "at \(along)")
        }
    }

    // MARK: Open ground

    @Test("a figure stands on open ground: off a road that runs along its line, on the next line")
    func figureKeepsOffCoveredGround() throws {
        let mark = try #require(Figures.mark(of: Self.tile, in: Self.frame))
        let near = try Self.line("780", below: 12)
        let far = try Self.line("790", below: -60)
        let road = Self.cover(rows: Int(mark.y + 8)..<Int(mark.y + 16))

        #expect(Self.layout([near, far]) { road }.placed == [far])
        #expect(Self.layout([near, far]) { Self.cover(rows: 0..<0) }.placed == [near])
        #expect(Self.layout([near, far]) { nil }.placed.isEmpty, "nor anywhere, where the cover could not be made")
    }

    /// The cover is a second drawing of the tile's water, buildings and
    /// roads, so it is made once, and only for a figure that has found its
    /// room among the names.
    @Test("the ground's cover is asked for once, and not at all where no figure finds room")
    func coverIsAskedForOnce() throws {
        let lines = [try Self.line("780", below: 12), try Self.line("790", below: -60)]
        let beside = VectorTileAddress(z: Self.tile.z, x: Self.tile.x + 1, y: Self.tile.y)
        var asked = 0
        let everywhere = { () -> VectorTileGroundCover? in
            asked += 1
            return Self.cover(rows: 0..<VectorTileRasterizer.pixelSize)
        }

        #expect(Self.layout(lines, cover: everywhere).placed.isEmpty)
        #expect(asked == 1, "though every spot of both lines was tried")
        asked = 0
        _ = Self.layout(lines, on: beside, cover: everywhere)
        _ = Self.layout([], cover: everywhere)
        _ = Self.layout(lines, taken: [Self.frame], cover: everywhere)
        #expect(asked == 0)
    }

    @Test("ground is covered wherever any of a pixel is, and nowhere beyond the picture")
    func coverReadsItsPixels() {
        let pixels = VectorTileRasterizer.pixelSize
        var coverage = [UInt8](repeating: 0, count: pixels * pixels)
        coverage[10 * pixels + 20] = 200
        coverage[30 * pixels + 40] = 1
        let cover = VectorTileGroundCover(side: pixels, coverage: coverage)

        #expect(cover.covers(CGRect(x: 18, y: 8, width: 4, height: 4)))
        #expect(cover.covers(CGRect(x: 20.2, y: 10.2, width: 0.5, height: 0.5)), "any part of a covered pixel")
        #expect(!cover.covers(CGRect(x: 21, y: 8, width: 4, height: 4)))
        #expect(cover.covers(CGRect(x: 38, y: 28, width: 4, height: 4)), "the edge of a path less than a pixel wide")
        #expect(!cover.covers(CGRect(x: 41, y: 31, width: 4, height: 4)))
        #expect(!cover.covers(CGRect(x: -50, y: -50, width: 40, height: 40)))
        #expect(!cover.covers(CGRect(x: CGFloat(pixels) + 5, y: 5, width: 40, height: 40)))
        #expect(cover.covers(CGRect(x: -50, y: -50, width: 80, height: 80)), "cut to the picture, and read")
    }
}
