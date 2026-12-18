//
//  TrailStrokeMarksTests.swift
//  OpenHikesSharedTests
//
//  What the Trail widget draws on its line beside the line: a border that
//  follows the map, the two ends, and the way behind the hiker at the line's
//  width with the way ahead thinner. Each is read off the pixels, because
//  the canvas keeps no record of what it was asked to paint.
//
//  Every drawing is one line along row 20 of a 100 × 40 bitmap, from 20 to
//  80, six points wide and opaque blue: it covers rows 17 to 22, and its
//  border the row either side of that.
//

import CoreGraphics
@testable import OpenHikesShared
import SwiftUI
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Trail stroke marks")
@MainActor
struct TrailStrokeMarksTests {
    private static let line = TrailStroke.Pieces(
        points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20)],
        pauseIndices: []
    )

    private static func draw(
        _ pieces: TrailStroke.Pieces = line,
        fix: CGPoint? = nil,
        casing: TrailStroke.Casing = .offMap,
        marks: TrailStroke.Marks = .unmarked
    ) throws -> TrailStrokeBitmap {
        try TrailStrokeBitmap.draw(
            pieces,
            tint: Color(red: 0, green: 0, blue: 1),
            lineWidth: 6,
            casing: casing,
            liveFixPoint: fix,
            marks: marks
        )
    }

    private enum Shade: Equatable {
        case clear, dark, light, tint, other
    }

    /// What a premultiplied pixel is, to the nearest thing the stroke
    /// paints. A border is translucent, so its shade is read from what it is
    /// a share of rather than from its bytes as they stand.
    private static func shade(_ pixel: [UInt8]) -> Shade {
        let alpha = Double(pixel[3])
        guard alpha > 12 else { return .clear }
        let red = Double(pixel[0]) / alpha, green = Double(pixel[1]) / alpha, blue = Double(pixel[2]) / alpha
        if red < 0.2, green < 0.2, blue < 0.2 { return .dark }
        if red > 0.8, green > 0.8, blue > 0.8 { return .light }
        if red < 0.3, green < 0.3, blue > 0.7 { return .tint }
        return .other
    }

    // MARK: The border

    @Test("the border follows the map: dark on a light one, white on a dark one, none on a flat fill")
    func borderFollowsTheMap() throws {
        // Row 16 is above the line and inside its border.
        let borders: [TrailStroke.Casing: Shade] = [.onLightMap: .dark, .onDarkMap: .light, .offMap: .clear]
        for casing in TrailStroke.Casing.allCases {
            let drawn = try Self.draw(casing: casing)
            #expect(Self.shade(drawn.pixel(x: 50, row: 16)) == borders[casing], "\(casing)")
            #expect(Self.shade(drawn.pixel(x: 50, row: 20)) == .tint, "\(casing)")
        }
    }

    @Test("the border is the one the map's own appearance asks for")
    func borderIsReadFromTheMap() {
        #expect(TrailStroke.Casing(map: .light) == .onLightMap)
        #expect(TrailStroke.Casing(map: .dark) == .onDarkMap)
    }

    // MARK: The ends

    @Test("a line drawn as it always was has no marks on it")
    func noMarksUnlessAsked() throws {
        let drawn = try Self.draw()
        #expect(Self.shade(drawn.pixel(x: 20, row: 20)) == .tint)
        #expect(Self.shade(drawn.pixel(x: 86, row: 20)) == .clear)
    }

    @Test("the start is a ring with a white middle, and the end a mark past the line's cap")
    func bothEndsAreMarked() throws {
        let drawn = try Self.draw(marks: TrailStroke.Marks(ends: .both))
        #expect(Self.shade(drawn.pixel(x: 20, row: 20)) == .light, "the ring's middle")
        #expect(Self.shade(drawn.pixel(x: 24, row: 20)) == .tint, "the ring")
        #expect(Self.shade(drawn.pixel(x: 86, row: 20)) == .light, "the end mark's ground")
        #expect(Self.shade(drawn.pixel(x: 82, row: 20)) == .tint, "the end mark")
    }

    @Test("a recording's trace marks where it began, and leaves its end to the hiker's dot")
    func startAlone() throws {
        let drawn = try Self.draw(marks: TrailStroke.Marks(ends: .start))
        #expect(Self.shade(drawn.pixel(x: 20, row: 20)) == .light)
        #expect(Self.shade(drawn.pixel(x: 86, row: 20)) == .clear)
    }

    @Test("on a light map the marks stand on the border's dark ground")
    func marksTakeTheBordersShade() throws {
        let drawn = try Self.draw(casing: .onLightMap, marks: TrailStroke.Marks(ends: .both))
        #expect(Self.shade(drawn.pixel(x: 86, row: 20)) == .dark)
        #expect(Self.shade(drawn.pixel(x: 20, row: 20)) == .light, "the ring's middle stays white")
    }

    /// A loop ends where it began. Two marks there would be one on top of
    /// the other.
    @Test("a line that ends where it began is marked once")
    func loopIsMarkedOnce() throws {
        let loop = TrailStroke.Pieces(
            points: [CGPoint(x: 20, y: 10), CGPoint(x: 80, y: 10), CGPoint(x: 80, y: 25), CGPoint(x: 28, y: 25)],
            pauseIndices: []
        )
        let drawn = try Self.draw(loop, marks: TrailStroke.Marks(ends: .both))
        #expect(Self.shade(drawn.pixel(x: 20, row: 10)) == .light, "the start's ring")
        // Where the end mark's ground would reach, beyond the line's cap.
        #expect(Self.shade(drawn.pixel(x: 21, row: 25)) == .clear)
    }

    // MARK: The way behind

    /// Row 17 is the top of the line at its full width, and outside it at
    /// half that.
    @Test("the way behind the hiker is the line's width, and the way ahead thinner")
    func wayBehindIsWider() throws {
        let drawn = try Self.draw(
            marks: TrailStroke.Marks(wayBehind: TrailWayBehind(position: 0.5, isTowardsStart: false))
        )
        #expect(Self.shade(drawn.pixel(x: 35, row: 17)) == .tint)
        #expect(Self.shade(drawn.pixel(x: 65, row: 17)) == .clear)
        #expect(Self.shade(drawn.pixel(x: 65, row: 20)) == .tint, "the way ahead is still a line")
    }

    @Test("walking back for the start, the wide part is the far side of the hiker")
    func wayBehindTowardsStart() throws {
        let drawn = try Self.draw(
            marks: TrailStroke.Marks(wayBehind: TrailWayBehind(position: 0.5, isTowardsStart: true))
        )
        #expect(Self.shade(drawn.pixel(x: 35, row: 17)) == .clear)
        #expect(Self.shade(drawn.pixel(x: 65, row: 17)) == .tint)
    }

    @Test("with nobody on it the whole line is drawn at its own width")
    func noHikerNoThinLine() throws {
        let drawn = try Self.draw()
        #expect(Self.shade(drawn.pixel(x: 35, row: 17)) == .tint)
        #expect(Self.shade(drawn.pixel(x: 65, row: 17)) == .tint)
    }

    /// An out-and-back cut at its turnaround has the thin way ahead lying
    /// along the wide way behind. Stroked apart in a tint the hiker made
    /// see-through, the line came out darker there than with nobody on it.
    @Test("a see-through tint is laid once where the way ahead runs over the way behind")
    func translucentTintIsLaidOnce() throws {
        let outAndBack = TrailStroke.Pieces(
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20), CGPoint(x: 20, y: 20)],
            pauseIndices: []
        )
        let tint = Color(red: 0, green: 0, blue: 1).opacity(0.5)
        let turnaround = TrailStroke.Marks(wayBehind: TrailWayBehind(position: 0.5, isTowardsStart: false))
        for casing in TrailStroke.Casing.allCases {
            let whole = try TrailStrokeBitmap.draw(outAndBack, tint: tint, lineWidth: 6, casing: casing)
            let cut = try TrailStrokeBitmap.draw(
                outAndBack,
                tint: tint,
                lineWidth: 6,
                casing: casing,
                marks: turnaround
            )
            let expected = Int(whole.pixel(x: 50, row: 20)[3])
            #expect(abs(Int(cut.pixel(x: 50, row: 20)[3]) - expected) <= 2, "\(casing)")
        }
        let plain = try TrailStrokeBitmap.draw(outAndBack, tint: tint, lineWidth: 6, casing: .offMap)
        #expect(abs(Int(plain.pixel(x: 50, row: 20)[3]) - 128) <= 2, "half the tint, once")
    }

    // MARK: The hiker

    /// A white ring on a pale map is lost wherever the hiker stands off the
    /// line, so there it takes the border's dark rim.
    @Test("the hiker's ring is white on every map, with a dark rim on a light one")
    func hikersRing() throws {
        let fix = CGPoint(x: 50, y: 20)
        for casing in TrailStroke.Casing.allCases {
            let drawn = try Self.draw(fix: fix, casing: casing)
            #expect(Self.shade(drawn.pixel(x: 50, row: 20)) == .tint, "\(casing)")
            #expect(Self.shade(drawn.pixel(x: 50, row: 14)) == .light, "\(casing)")
        }
        // Row 11 is past the ring, and inside the rim alone.
        let onLightMap = try Self.draw(fix: fix, casing: .onLightMap)
        let onDarkMap = try Self.draw(fix: fix, casing: .onDarkMap)
        #expect(Self.shade(onLightMap.pixel(x: 50, row: 11)) == .dark)
        #expect(Self.shade(onDarkMap.pixel(x: 50, row: 11)) == .clear)
    }
}

// swiftlint:enable no_magic_numbers
