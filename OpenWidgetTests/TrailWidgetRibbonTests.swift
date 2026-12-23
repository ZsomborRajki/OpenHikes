//
//  TrailWidgetRibbonTests.swift
//  OpenWidgetTests
//
//  The Trail widget's foot: the elevation ribbon on its bottom edge, which
//  part of it is behind the hiker, where the bottom line stands over it, and
//  how the map is darkened behind what stands there. The ribbon is drawn in
//  a canvas, so what is held here is the arithmetic the canvas is given. How
//  tall it stands is `TrailWidgetRibbonHeightTests`'.
//

import CoreGraphics
import Foundation
@testable import OpenHikesShared
import SwiftUI
import Testing
import WidgetKit

@Suite("Trail widget ribbon")
struct TrailWidgetRibbonTests {
    /// A small widget's ribbon: as wide as the widget, with the route drawn
    /// from 12 to 146 of it.
    private static let size = CGSize(width: 158, height: 16)
    private static let sideInset: Double = 12
    private static let middle: Double = 79

    private static func rect(_ position: Double, towardsStart: Bool = false) -> CGRect {
        TrailWidgetRibbon.rect(
            behind: TrailWayBehind(position: position, isTowardsStart: towardsStart),
            in: size,
            sideInset: sideInset
        )
    }

    private static func mark(_ position: Double, sideInset: Double = sideInset) throws -> CGPoint {
        // Up from the lowest point to the highest, halfway along, and down.
        let profile = try #require(TrailStatsProfile(heights: [600, 1000, 800]))
        return TrailWidgetRibbon.mark(
            of: TrailWayBehind(position: position, isTowardsStart: false),
            on: profile,
            in: size,
            sideInset: sideInset
        )
    }

    // MARK: The ground behind the hiker

    @Test("going for the end, the ground behind runs from the widget's side to where the hiker stands")
    func behindTowardsEnd() {
        #expect(Self.rect(0.5) == CGRect(x: 0, y: 0, width: Self.middle, height: 16))
    }

    @Test("going back for the start, it runs from the hiker to the widget's other side")
    func behindTowardsStart() {
        #expect(Self.rect(0.5, towardsStart: true) == CGRect(x: Self.middle, y: 0, width: Self.middle, height: 16))
    }

    /// The level ground past an end of the route goes with that end, so a
    /// hiker standing on the end has not left it behind.
    @Test("with nothing behind the hiker nothing is filled, the widget's side included")
    func nothingBehind() {
        #expect(Self.rect(0).isEmpty)
        #expect(Self.rect(1, towardsStart: true).isEmpty)
    }

    @Test("at the far end the whole ribbon is behind, out to both sides")
    func everythingBehind() {
        let whole = CGRect(origin: .zero, size: Self.size)
        #expect(Self.rect(1) == whole)
        #expect(Self.rect(0, towardsStart: true) == whole)
    }

    // MARK: The hiker's mark

    @Test("the hiker stands on the route, which starts and ends at the widget's padding")
    func markIsOnTheRoute() throws {
        #expect(try Self.mark(0).x == Self.sideInset)
        #expect(try Self.mark(0.5).x == Self.middle)
        #expect(try Self.mark(1).x == Self.size.width - Self.sideInset)
    }

    @Test("the mark is higher at the route's top than at its foot, and inside the ribbon at both")
    func markFollowsTheGround() throws {
        let foot = try Self.mark(0), top = try Self.mark(0.5)
        #expect(top.y < foot.y)
        #expect(top.y > 0)
        #expect(foot.y < Self.size.height)
    }

    @Test("with no room at its sides the mark is held inside the ribbon, not cut off by it")
    func markIsHeldInside() throws {
        let first = try Self.mark(0, sideInset: 0), last = try Self.mark(1, sideInset: 0)
        #expect(first.x > 0)
        #expect(last.x < Self.size.width)
        #expect(first.x == Self.size.width - last.x)
    }

    // MARK: The outline

    @Test("a piece's ground runs along its line, then down to the floor and back")
    func outlineOfAPiece() throws {
        let points = [CGPoint(x: 10, y: 8), CGPoint(x: 20, y: 4), CGPoint(x: 30, y: 6)]
        let outline = try #require(TrailProfileOutline(through: points, floor: 16))
        var line = Path()
        line.addLines(points)
        var ground = Path()
        ground.addLines(points + [CGPoint(x: 30, y: 16), CGPoint(x: 10, y: 16)])
        ground.closeSubpath()
        #expect(outline.line == line)
        #expect(outline.ground == ground)
    }

    /// A path that only moves to a point strokes nothing, round cap or not.
    @Test("a piece of one height has a line to stroke, which its cap makes a dot, and no piece has no outline")
    func outlineOfOnePoint() throws {
        let point = CGPoint(x: 10, y: 8)
        let outline = try #require(TrailProfileOutline(through: [point], floor: 16))
        var dot = Path()
        dot.addLines([point, point])
        #expect(outline.line == dot)
        #expect(TrailProfileOutline(through: [], floor: 16) == nil)
    }

    // MARK: Its foot

    private static func foot(
        ribbon: Double?,
        words: Bool,
        margin: Double,
        padding: Double = 12
    ) -> TrailWidgetContent.Foot {
        TrailWidgetContent.Foot(ribbonHeight: ribbon, hasWords: words, padding: padding, margin: margin)
    }

    /// The words are 20 tall and stand 4 off what is under them.
    @Test("the bottom line stands on a ribbon on the widget's edge, whatever margin the system gives the content")
    func wordsStandOnTheRibbon() {
        // A Home Screen widget's margin, none at all, and one taller than
        // the ribbon and its gap.
        for margin in [16.0, 0, 20] {
            let foot = Self.foot(ribbon: 16, words: true, margin: margin)
            #expect(margin + foot.bottomPadding == 20, "\(margin)")
            #expect(foot.height == 40, "\(margin)")
        }
        let large = Self.foot(ribbon: 30, words: true, margin: 16, padding: 14)
        #expect(large.bottomPadding == 18)
        #expect(large.height == 54)
    }

    @Test("a margin taller than the ribbon holds the bottom line up, and the foot is counted from there")
    func marginHoldsTheWordsUp() {
        let foot = Self.foot(ribbon: 16, words: true, margin: 26)
        #expect(foot.bottomPadding == 0)
        #expect(foot.height == 46)
    }

    @Test("a ribbon alone is the foot, and the content keeps its padding")
    func ribbonAlone() {
        let foot = Self.foot(ribbon: 16, words: false, margin: 16)
        #expect(foot.bottomPadding == 12)
        #expect(foot.height == 16)
    }

    @Test("with no ribbon on the edge the content stands on its padding, as it did")
    func noRibbonOnTheEdge() {
        let bare = Self.foot(ribbon: nil, words: false, margin: 16)
        #expect(bare.bottomPadding == 12)
        #expect(bare.height == 0)

        let words = Self.foot(ribbon: nil, words: true, margin: 16)
        #expect(words.bottomPadding == 12)
        #expect(words.height == 52)
    }

    @Test("the large widget's ribbon is the taller, and each family's least is under its full height")
    func ribbonHeights() {
        for family in TrailWidget.systemFamilies {
            let layout = TrailWidgetLayout(family: family)
            #expect(layout.leastRibbonHeight < layout.ribbonHeight, "\(family)")
        }
        #expect(
            TrailWidgetLayout(family: .systemLarge).ribbonHeight
                > TrailWidgetLayout(family: .systemMedium).ribbonHeight
        )
    }

    // MARK: The scrim behind it

    @Test("a widget with nothing on its foot keeps the band the hairline had")
    func scrimWithNoFoot() {
        let scrim = TrailWidgetContent.bottomScrim(foot: 0, hasWords: false, height: 158)
        #expect(scrim.clearLocation == 0.82)
        #expect(scrim.opacity == 0.32)
    }

    @Test("the map is darkened from above what stands on the foot, and more behind words")
    func scrimGrowsWithTheFoot() {
        let bare = TrailWidgetContent.bottomScrim(foot: 0, hasWords: false, height: 158)
        let ribbon = TrailWidgetContent.bottomScrim(foot: 16, hasWords: false, height: 158)
        let words = TrailWidgetContent.bottomScrim(foot: 40, hasWords: true, height: 158)

        #expect(ribbon.clearLocation < bare.clearLocation)
        #expect(ribbon.clearLocation * 158 < 158 - 16, "the darkening begins above the ribbon")
        #expect(ribbon.opacity > bare.opacity)

        #expect(words.clearLocation < ribbon.clearLocation)
        #expect(words.clearLocation * 158 < 158 - 40, "and above the bottom line")
        #expect(words.opacity > ribbon.opacity)
    }

    /// The top band ends above the middle, and the map is owed what is left
    /// between the two.
    @Test("the bottom band never starts above the middle of the widget, nor below where the hairline's did")
    func scrimKeepsTheMiddle() {
        #expect(TrailWidgetContent.bottomScrim(foot: 120, hasWords: true, height: 158).clearLocation == 0.5)
        #expect(TrailWidgetContent.bottomScrim(foot: 30, hasWords: false, height: 354).clearLocation == 0.82)
        #expect(TrailWidgetContent.bottomScrim(foot: 16, hasWords: false, height: 0).clearLocation == 0.82)
    }
}
