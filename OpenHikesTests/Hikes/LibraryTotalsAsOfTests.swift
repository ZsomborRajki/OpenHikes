//
//  LibraryTotalsAsOfTests.swift
//  OpenHikesTests
//
//  *Totals* is summed as of a moment, and an outing dated after it has not
//  been walked yet (#1703). A timed GPX can carry stamps that lie ahead, and
//  it used to count: in this year so far, which the screen holds against
//  last year by this day, and in every figure after it. These hold the cut
//  to the moment itself — an outing at it counts, one later the same day or
//  on a later day does not — on every figure the screen draws, with a hike
//  cut and placed by its clock.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Library totals as of now")
struct LibraryTotalsAsOfTests {
    private static let calendar: Calendar = {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return utc
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    /// Noon on 10 March 2026, the moment every library here is summed at.
    private static let now = date(2026, 3, 10, hour: 12)

    private static func totals(_ hikes: [LibraryHikeFacts], _ walks: [LibraryWalkFacts] = []) -> LibraryTotals {
        LibraryTotals(hikes: hikes, walks: walks, asOf: now, calendar: calendar)
    }

    /// The issue's library: a 4 km recording on 8 March, a 20 km timed GPX
    /// dated 12 March, and 6 km walked before 10 March last year. Counting
    /// the GPX made this year 24 km and ahead of last year's 6.
    @Test("this year so far is what was walked by now, and is behind last year by now")
    func thisYearIsCutAtNow() throws {
        let totals = Self.totals([
            .hike(on: Self.date(2026, 3, 8), meters: 4000),
            .hike(on: Self.date(2026, 3, 12), meters: 20_000),
            .hike(on: Self.date(2025, 3, 1), meters: 6000),
        ])

        #expect(totals.thisYear.distanceMeters == 4000)
        #expect(totals.thisYear.outings == 1)
        #expect(totals.lastYearByNow.distanceMeters == 6000)
        let highlight = try #require(TotalsDistanceHighlight(totals: totals))
        #expect(highlight.standing == .behind)
        #expect(highlight.thisYearMeters == 4000)
        #expect(highlight.lastYearMeters == 6000)
    }

    @Test("an outing at the moment counts, and one later today or on a later day does not")
    func theMomentItself() {
        let totals = Self.totals([
            .hike(on: Self.now, meters: 700),
            .hike(on: Self.now.addingTimeInterval(1), meters: 5000),
            .hike(on: Self.date(2026, 3, 10, hour: 18), meters: 3000),
            .hike(on: Self.date(2026, 3, 11), meters: 9000),
        ])

        #expect(totals.thisYear.distanceMeters == 700)
        #expect(totals.thisYear.outings == 1)
        #expect(totals.allTime.distanceMeters == 700)
        #expect(totals.monthsThisYear[2].distanceMeters == 700)
    }

    @Test("a walk along a saved trail that begins after now is not counted yet")
    func aWalkAheadIsNotCounted() {
        let trail = UUID()
        let totals = Self.totals(
            [.hike(on: nil, meters: 8000, id: trail)],
            [
                .walk(of: trail, on: Self.now.addingTimeInterval(-3600), covered: 2000),
                .walk(of: trail, on: Self.now.addingTimeInterval(3600), covered: 5000),
            ]
        )

        #expect(totals.thisYear.distanceMeters == 2000)
        #expect(totals.allTime.outings == 1)
    }

    /// Longer, higher and steeper than anything walked, and in no figure.
    @Test("a hike dated ahead is in no figure: not all time, a month or a record")
    func aHikeAheadIsInNoFigure() {
        let totals = Self.totals([
            .hike(on: Self.date(2026, 2, 1), meters: 3000, title: "Walked", climb: 200, highest: 900),
            .hike(on: Self.date(2026, 3, 12), meters: 20_000, title: "Ahead", climb: 3000, highest: 3500),
            .hike(on: Self.date(2027, 6, 1), meters: 40_000, title: "Next year", climb: 5000, highest: 4000),
        ])

        #expect(totals.allTime.distanceMeters == 3000)
        #expect(totals.allTime.outings == 1)
        #expect(totals.monthsThisYear.reduce(0) { $0 + $1.distanceMeters } == 3000)
        #expect(totals.longest?.title == "Walked")
        #expect(totals.highest?.title == "Walked")
        #expect(totals.steepest?.title == "Walked")
    }

    /// The date saved with a hike never reaches the facts:
    /// `LibraryTotalsSweepTests` holds the sweep to that.
    @Test("a hike is placed and cut by when its clock begins")
    func aHikeIsPlacedByItsClock() {
        let totals = Self.totals([
            .hike(on: Self.date(2026, 3, 10, hour: 18), meters: 20_000),
            .hike(on: Self.date(2026, 3, 10, hour: 8), meters: 4000),
            .hike(on: Self.date(2025, 12, 31, hour: 10), meters: 6000),
        ])

        #expect(totals.thisYear.distanceMeters == 4000)
        #expect(totals.thisYear.outings == 1)
        #expect(totals.monthsThisYear[2].distanceMeters == 4000)
        #expect(totals.lastYear.distanceMeters == 6000)
        #expect(totals.monthsLastYear[11].distanceMeters == 6000)
        #expect(totals.allTime.distanceMeters == 10_000)
    }

    /// The morning's track, and a walk along a saved trail begun in its last
    /// half hour.
    @Test("the time a walk gives up to a hike walked by now is counted by that hike")
    func aWalkGivesUpTimeOnlyToACountedHike() {
        let morning = Self.date(2026, 3, 10, hour: 8)
        let trail = UUID()
        let totals = Self.totals(
            [
                .hike(on: nil, meters: 8000, id: trail),
                .hike(on: morning, meters: 4000, lasting: 3600),
            ],
            [.walk(of: trail, on: morning.addingTimeInterval(1800), covered: 2000, lasting: 2 * 3600)]
        )

        #expect(totals.allTime.outings == 2)
        #expect(totals.allTime.distanceMeters == 4000 + 1500)
    }

    /// A walk stamped by a clock that ran ahead can end after now, over a
    /// hike that has not begun. That hike is in no figure, so it keeps
    /// nothing from the walk.
    @Test("a clock that begins after now keeps nothing from a walk begun before it")
    func aClockAheadKeepsNothingFromAWalk() {
        let trail = UUID()
        let totals = Self.totals(
            [
                .hike(on: nil, meters: 8000, id: trail),
                .hike(on: Self.now.addingTimeInterval(1800), meters: 9000, lasting: 3600),
            ],
            [.walk(of: trail, on: Self.now.addingTimeInterval(-3600), covered: 2000, lasting: 2 * 3600)]
        )

        #expect(totals.allTime.outings == 1)
        #expect(totals.allTime.distanceMeters == 2000)
    }
}
