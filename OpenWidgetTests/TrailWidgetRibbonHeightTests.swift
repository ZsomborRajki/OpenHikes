//
//  TrailWidgetRibbonHeightTests.swift
//  OpenWidgetTests
//
//  How tall the Trail widget's ribbon stands under a line that leaves it a
//  given room, worked out by hand. Every ribbon here is a small widget's:
//  158 wide, its route drawn from 28 to 130, at most 16 tall and at least 9.
//  Its line is 1.25 wide, its floor 3 and the room over its highest point
//  4, and it keeps 1.5 clear of what is over it.
//

import CoreGraphics
@testable import OpenHikesShared
import SwiftUI
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Trail widget ribbon height")
@MainActor
struct TrailWidgetRibbonHeightTests {
    private static let width: Double = 158

    private static func ribbon(_ heights: [Double], hiker: Double? = nil) throws -> TrailWidgetRibbon {
        TrailWidgetRibbon(
            profile: try #require(TrailStatsProfile(heights: heights)),
            wayBehind: hiker.map { TrailWayBehind(position: $0, isTowardsStart: false) },
            tint: .green,
            onMap: true,
            sideInset: 28
        )
    }

    /// The room over each place across the widget.
    private static func room(_ room: (Double) -> Double) -> TrailLineRoom {
        TrailLineRoom(columns: stride(from: 0, to: width, by: 2).map { CGFloat(room($0)) })
    }

    private static func height(of ribbon: TrailWidgetRibbon, under room: TrailLineRoom?) -> Double {
        ribbon.height(under: room, within: 9...16, width: width)
    }

    @Test("with no map under the line, or nothing drawn over it, the ribbon stands at its full height")
    func openGround() throws {
        let climb = try Self.ribbon([600, 1000])
        #expect(Self.height(of: climb, under: nil) == 16)
        #expect(Self.height(of: climb, under: Self.room { _ in .infinity }) == 16)
        // Its highest point is 12.625 up with its line, and keeps 1.5 clear.
        #expect(Self.height(of: climb, under: Self.room { _ in 14.125 }) == 16)
    }

    @Test("a line that comes down to the ribbon's high ground lowers the ribbon to stay clear of it")
    func lowLineLowersTheRibbon() throws {
        let climb = try Self.ribbon([600, 1000])
        // 12 less the clearance, the floor and half the line is 6.875 of rise.
        #expect(Self.height(of: climb, under: Self.room { _ in 12 }) == 13.875)
        #expect(Self.height(of: climb, under: Self.room { _ in 14 }) == 15.875)
    }

    /// The trail whose lowest point is its start, with its ring: the
    /// commonest shape there is, and no reason to flatten the climb.
    @Test("a line low over the ribbon's low ground changes nothing: that ground is drawn at the floor")
    func lowGroundSaysNothing() throws {
        // Level until halfway, at 79, then up.
        let late = try Self.ribbon([600, 600, 1000])
        #expect(Self.height(of: late, under: Self.room { $0 < 76 ? 5 : .infinity }) == 16)
        // And low over the level ground past the route's start.
        #expect(Self.height(of: try Self.ribbon([600, 1000]), under: Self.room { $0 < 26 ? 5 : .infinity }) == 16)
        // The same room over where it has risen does lower it.
        #expect(Self.height(of: late, under: Self.room { $0 < 110 ? 5 : .infinity }) < 16)
    }

    @Test("the room is each place's own: the ribbon is lowered by the tightest place for the ground under it")
    func tightestPlaceDecides() throws {
        let climb = try Self.ribbon([600, 1000])
        // Halfway up at 79: the 6.875 of rise 12 allows is all of 13.75 there.
        let half = Self.height(of: climb, under: Self.room { $0 < 80 ? 12 : .infinity })
        #expect(half == 16)
        let all = Self.height(of: climb, under: Self.room { $0 < 132 ? 12 : .infinity })
        #expect(all == 13.875)
    }

    @Test("the hiker's mark stands taller than the line it is on, and is kept clear too")
    func hikersMarkNeedsMore() throws {
        let room = Self.room { _ in 14 }
        // Its ring reaches 4 up from the line: 5.5 of rise.
        #expect(Self.height(of: try Self.ribbon([600, 1000], hiker: 1), under: room) == 12.5)
        // On the floor it asks for nothing.
        #expect(Self.height(of: try Self.ribbon([600, 1000], hiker: 0), under: room) == 15.875)
        // Only where it stands.
        let aside = Self.room { $0 > 100 ? 14 : .infinity }
        #expect(Self.height(of: try Self.ribbon([1000, 600], hiker: 0), under: aside) == 16)
    }

    @Test("the ribbon is never lower than its least, whatever is over it")
    func neverBelowTheLeast() throws {
        let climb = try Self.ribbon([600, 1000], hiker: 0.5)
        #expect(Self.height(of: climb, under: Self.room { _ in 6 }) == 9)
        #expect(Self.height(of: climb, under: Self.room { _ in -40 }) == 9)
    }

    @Test("a ribbon with no width keeps its height")
    func noWidth() throws {
        let climb = try Self.ribbon([600, 1000])
        #expect(climb.height(under: Self.room { _ in 0 }, within: 9...16, width: 0) == 16)
    }
}

// swiftlint:enable no_magic_numbers
