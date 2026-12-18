//
//  TrailLineRoomTests.swift
//  OpenHikesSharedTests
//
//  The room a trail's line leaves under itself, which the Trail widget's
//  ribbon is sized by. Held three ways: to figures worked out by hand, to
//  the pixels the line is drawn in, and to the map a widget of Apple's own
//  size is filled with.
//
//  The drawings are `TrailStrokeBitmap`'s: 100 × 40, a line six points wide.
//

import CoreGraphics
import Foundation
@testable import OpenHikesShared
import RealModule
import SwiftUI
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Trail line room")
@MainActor
struct TrailLineRoomTests {
    private static let view = CGSize(width: TrailStrokeBitmap.width, height: TrailStrokeBitmap.height)
    private static let level = [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20)]

    private static func reach(_ ends: TrailEndMarks = .neither) -> TrailStroke.Reach {
        TrailStroke.Reach(lineWidth: 6, casing: .onLightMap, ends: ends)
    }

    private static func room(
        _ points: [CGPoint],
        pauses: [Int] = [],
        fix: CGPoint? = nil,
        ends: TrailEndMarks = .neither
    ) -> TrailLineRoom {
        TrailStroke.room(
            under: TrailStroke.Pieces(points: points, pauseIndices: pauses),
            liveFixPoint: fix,
            reach: reach(ends),
            in: view
        )
    }

    // MARK: What reaches how far

    @Test("each thing on a line reaches as far as it is drawn")
    func reachIsWhatIsDrawn() throws {
        let marked = TrailStroke.Reach(lineWidth: 4, casing: .onLightMap, ends: .both)
        #expect(marked.line == 3.25)
        #expect(marked.start == 5)
        #expect(try #require(marked.end).isApproximatelyEqual(to: 5.8, absoluteTolerance: 0.001))
        #expect(marked.hiker.isApproximatelyEqual(to: 5.95, absoluteTolerance: 0.001))

        let bare = TrailStroke.Reach(lineWidth: 4, casing: .offMap, ends: .neither)
        #expect(bare.line == 2)
        #expect(bare.start == nil)
        #expect(bare.end == nil)
        #expect(bare.hiker.isApproximatelyEqual(to: 5.2, absoluteTolerance: 0.001))

        let trace = TrailStroke.Reach(lineWidth: 4, casing: .onDarkMap, ends: .start)
        #expect(trace.line == 3.25)
        #expect(trace.start == 5)
        #expect(trace.end == nil)
    }

    // MARK: By hand

    /// The line's border is 2.5 wider than its six points: 4.25 each way.
    @Test("a level line leaves the view's height under it, less its own half, and nothing beside it is taken")
    func levelLine() {
        let room = Self.room(Self.level)
        #expect(room.least(over: 30...70) == 15.75)
        #expect(room.least(over: 0...12) == .infinity)
        #expect(room.least(over: 90...99) == .infinity)
        #expect(room.least(over: 0...100) == 15.75)
    }

    @Test("an end mark and the hiker reach further down than the line does")
    func marksReachFurther() {
        let room = Self.room(Self.level, fix: CGPoint(x: 50, y: 24), ends: .both)
        #expect(room.least(over: 20...20) == 12.5)
        #expect(room.least(over: 80...80).isApproximatelyEqual(to: 11.3, absoluteTolerance: 0.001))
        #expect(room.least(over: 50...50).isApproximatelyEqual(to: 7.45, absoluteTolerance: 0.001))
        // Between them, the line alone.
        #expect(room.least(over: 34...36) == 15.75)
    }

    @Test("a recording's trace has no end mark to make room for")
    func startAlone() {
        let room = Self.room(Self.level, ends: .start)
        #expect(room.least(over: 20...20) == 12.5)
        #expect(room.least(over: 80...80) == 15.75)
    }

    @Test("the room is each column's own: a line that falls leaves less where it is lower")
    func roomIsByColumn() {
        let room = Self.room([CGPoint(x: 10, y: 5), CGPoint(x: 90, y: 30)])
        #expect(room.least(over: 10...12) > room.least(over: 48...50))
        #expect(room.least(over: 48...50) > room.least(over: 88...90))
        #expect(room.least(over: 0...100) == 5.75)
    }

    @Test("a paused stretch and a piece of one point take their room too")
    func everyPieceCounts() {
        // Walked to 40, driven down to 70, and one fix there.
        let room = Self.room(
            [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 10), CGPoint(x: 70, y: 30)],
            pauses: [2]
        )
        #expect(room.least(over: 20...30) == 25.75)
        #expect(room.least(over: 70...70) == 5.75)
        #expect(room.least(over: 54...56) < 25.75)
    }

    // MARK: Against the pixels

    /// The lowest painted pixel in each column of the room, as room.
    private static func drawnRoom(_ bitmap: TrailStrokeBitmap) -> [CGFloat] {
        let width = Int(TrailLineRoom.columnWidth)
        return stride(from: 0, to: TrailStrokeBitmap.width, by: width).map { left in
            let lowest = (0..<TrailStrokeBitmap.height).last { row in
                (left..<left + width).contains { bitmap.pixel(x: $0, row: row)[3] > 12 }
            }
            return lowest.map { CGFloat(TrailStrokeBitmap.height - $0 - 1) } ?? .infinity
        }
    }

    /// A pixel is painted or not, so the drawing is known to the point.
    @Test("no column is said to have more room than the drawing leaves, and the tightest is exact", arguments: [
        [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20)],
        [CGPoint(x: 12, y: 8), CGPoint(x: 88, y: 28)],
        [CGPoint(x: 15, y: 26), CGPoint(x: 40, y: 8), CGPoint(x: 60, y: 27), CGPoint(x: 85, y: 12)],
        [CGPoint(x: 50, y: 6), CGPoint(x: 52, y: 30)],
    ])
    func roomIsWhatIsDrawn(points: [CGPoint]) throws {
        let pieces = TrailStroke.Pieces(points: points, pauseIndices: [])
        let fix = CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2)
        let drawn = try Self.drawnRoom(TrailStrokeBitmap.draw(
            pieces,
            tint: Color(red: 0, green: 0, blue: 1),
            lineWidth: 6,
            casing: .onLightMap,
            liveFixPoint: fix,
            marks: TrailStroke.Marks(ends: .both, wayBehind: TrailWayBehind(position: 0.5, isTowardsStart: false))
        ))
        let room = TrailStroke.room(under: pieces, liveFixPoint: fix, reach: Self.reach(.both), in: Self.view)

        #expect(room.columns.count == drawn.count)
        for (column, pair) in zip(room.columns, drawn).enumerated() {
            #expect(pair.0 <= pair.1 + 1, "column \(column): \(pair.0) said, \(pair.1) drawn")
        }
        let tightest = try #require(room.columns.min()), drawnTightest = try #require(drawn.min())
        #expect(tightest.isApproximatelyEqual(to: drawnTightest, absoluteTolerance: 1.5))
    }

    // MARK: Lines that leave the view

    @Test("a leg that runs far out of the view is walked only where it is in it")
    func farLegsAreCut() {
        let room = Self.room([
            CGPoint(x: -4e7, y: 20), CGPoint(x: 50, y: 20), CGPoint(x: 50, y: 6e9),
        ])
        #expect(room.least(over: 10...30) == 15.75)
        // Out of the view's foot: less than no room.
        #expect(room.least(over: 50...50) < 0)
        #expect(room.least(over: 60...99) == .infinity)
    }

    @Test("a point that is nowhere takes no room, and stops nothing")
    func pointsNowhere() {
        let huge = CGFloat.greatestFiniteMagnitude
        let room = Self.room([
            CGPoint(x: CGFloat.nan, y: 5), CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20),
            CGPoint(x: CGFloat.infinity, y: 3), CGPoint(x: -huge, y: huge), CGPoint(x: huge, y: -huge),
        ])
        #expect(room.least(over: 30...70) == 15.75)
        #expect(Self.room([]).least(over: 0...100) == .infinity)
        let endless = TrailStroke.room(
            under: TrailStroke.Pieces(points: Self.level, pauseIndices: []),
            liveFixPoint: nil,
            reach: Self.reach(),
            in: CGSize(width: CGFloat.infinity, height: 40)
        )
        #expect(endless.least(over: 0...100) == .infinity)
    }

    // MARK: On a widget's map

    /// A trail that runs due south, framed as the renderer frames it.
    private static let southward: [SharedTrailSnapshot.CodableCoordinate] = [
        .init(latitude: 47.60, longitude: 13.00),
        .init(latitude: 47.56, longitude: 13.00),
    ]

    /// The maps the renderer makes of `trail`: one of each shape, framed
    /// round it.
    private static func basemaps(of trail: [SharedTrailSnapshot.CodableCoordinate]) throws -> TrailBasemapSet {
        let coverage = try #require(UnitMercatorRect(bounding: trail))
        let images = TrailBasemapVariant.allCases.map { variant in
            TrailBasemap(
                fileName: "\(variant.rawValue).jpg",
                variant: variant,
                appearance: .light,
                pixelWidth: Int(variant.pointSize.width) * 2,
                pixelHeight: Int(variant.pointSize.height) * 2,
                visibleRect: coverage.framed(toAspectRatio: variant.aspectRatio)
            )
        }
        return TrailBasemapSet(hikeID: UUID(), coverage: coverage, images: images)
    }

    /// The Trail widget's map of `trail`, as a medium or a large one draws
    /// its line.
    private static func map(
        of trail: [SharedTrailSnapshot.CodableCoordinate],
        basemaps: TrailBasemapSet?
    ) -> TrailMapView {
        TrailMapView(polyline: trail, basemaps: basemaps, tint: .green, lineWidth: 4, ends: .both)
    }

    private static func map(of trail: [SharedTrailSnapshot.CodableCoordinate]) throws -> TrailMapView {
        try map(of: trail, basemaps: basemaps(of: trail))
    }

    /// A medium widget is a little wider than the map rendered for it, so
    /// the fill crops the map's top and bottom: of the 17.5 points the
    /// framing leaves under a trail that fills its height, 15.5 are left
    /// under the line's middle, and the end mark stands 5.8 into those.
    @Test("a medium widget's map leaves under ten points beneath a trail that fills its height")
    func mediumWidgetCropsTheRoom() throws {
        let size = CGSize(width: 321, height: 148)
        let room = try #require(Self.map(of: Self.southward).lineRoom(in: size, appearance: .light))
        #expect(room.least(over: 0...321).isApproximatelyEqual(to: 9.7, absoluteTolerance: 0.2))
        #expect(room.least(over: 0...150) == .infinity)

        // Walked the other way it ends at the top, and the start's ring is
        // what stands lowest.
        let northward = try #require(
            Self.map(of: Self.southward.reversed()).lineRoom(in: size, appearance: .light)
        )
        #expect(northward.least(over: 0...321).isApproximatelyEqual(to: 10.5, absoluteTolerance: 0.2))
    }

    @Test("a small widget's square map is not cropped, and leaves the framing's room")
    func smallWidgetKeepsTheFraming() throws {
        let room = try #require(
            Self.map(of: Self.southward).lineRoom(in: CGSize(width: 158, height: 158), appearance: .light)
        )
        // 0.15 / 1.3 of 158, less the end mark.
        #expect(room.least(over: 0...158).isApproximatelyEqual(to: 18.23 - 5.8, absoluteTolerance: 0.2))
    }

    @Test("a view with no map, no size or no line to draw has no room to give")
    func noMapNoRoom() throws {
        let size = CGSize(width: 158, height: 158)
        #expect(Self.map(of: Self.southward, basemaps: nil).lineRoom(in: size, appearance: .light) == nil)
        #expect(try Self.map(of: Self.southward).lineRoom(in: .zero, appearance: .light) == nil)
        let onePoint = try Self.map(of: [Self.southward[0]], basemaps: Self.basemaps(of: Self.southward))
        #expect(onePoint.lineRoom(in: size, appearance: .light) == nil)
    }
}

// swiftlint:enable no_magic_numbers
