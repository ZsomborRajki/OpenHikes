//
//  LibraryTotalsAsOfTests.swift
//  OpenHikesTests
//
//  *Totals* is summed as of a moment, and an outing dated after it has not
//  been walked yet (#1703). A timed GPX can carry stamps that lie ahead, and
//  it used to count: in this year so far, which the screen holds against
//  last year by this day, and in every figure after it. These hold the cut
//  to the moment itself — an outing at it counts, one later the same day or
//  on a later day does not — on every figure the screen draws.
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

    private static func hike(
        on date: Date,
        meters: Double,
        id: UUID = UUID(),
        title: String = "Walk",
        climb: Double = 100,
        highest: Double = 1000,
        clock: Bool = true
    ) -> LibraryHikeFacts {
        LibraryHikeFacts(
            hikeID: id,
            title: title,
            date: date,
            distanceMeters: meters,
            climbMeters: climb,
            highestMeters: highest,
            movingSeconds: clock ? 3600 : nil,
            clock: clock ? DateInterval(start: date, duration: 3600) : nil,
            isFromCommunity: false
        )
    }

    private static func walk(of hikeID: UUID, on date: Date, covered: Double) -> LibraryWalkFacts {
        LibraryWalkFacts(
            hikeID: hikeID,
            startedAt: date,
            endedAt: date.addingTimeInterval(1800),
            coveredMeters: covered,
            walkedMeters: covered,
            activeSeconds: 1800,
            climbMeters: 0,
            isRecordingsOwn: false,
            trailHasChanged: false
        )
    }

    private static func totals(_ hikes: [LibraryHikeFacts], _ walks: [LibraryWalkFacts] = []) -> LibraryTotals {
        LibraryTotals(hikes: hikes, walks: walks, asOf: now, calendar: calendar)
    }

    /// The issue's library: a 4 km recording on 8 March, a 20 km timed GPX
    /// dated 12 March, and 6 km walked before 10 March last year. Counting
    /// the GPX made this year 24 km and ahead of last year's 6.
    @Test("this year so far is what was walked by now, and is behind last year by now")
    func thisYearIsCutAtNow() throws {
        let totals = Self.totals([
            Self.hike(on: Self.date(2026, 3, 8), meters: 4000),
            Self.hike(on: Self.date(2026, 3, 12), meters: 20_000),
            Self.hike(on: Self.date(2025, 3, 1), meters: 6000),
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
            Self.hike(on: Self.now, meters: 700),
            Self.hike(on: Self.now.addingTimeInterval(1), meters: 5000),
            Self.hike(on: Self.date(2026, 3, 10, hour: 18), meters: 3000),
            Self.hike(on: Self.date(2026, 3, 11), meters: 9000),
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
            [Self.hike(on: Self.date(2025, 1, 5), meters: 8000, id: trail, clock: false)],
            [
                Self.walk(of: trail, on: Self.now.addingTimeInterval(-3600), covered: 2000),
                Self.walk(of: trail, on: Self.now.addingTimeInterval(3600), covered: 5000),
            ]
        )

        #expect(totals.thisYear.distanceMeters == 2000)
        #expect(totals.allTime.outings == 1)
    }

    /// Longer, higher and steeper than anything walked, and in no figure.
    @Test("a hike dated ahead is in no figure: not all time, a month or a record")
    func aHikeAheadIsInNoFigure() {
        let totals = Self.totals([
            Self.hike(on: Self.date(2026, 2, 1), meters: 3000, title: "Walked", climb: 200, highest: 900),
            Self.hike(on: Self.date(2026, 3, 12), meters: 20_000, title: "Ahead", climb: 3000, highest: 3500),
            Self.hike(on: Self.date(2027, 6, 1), meters: 40_000, title: "Next year", climb: 5000, highest: 4000),
        ])

        #expect(totals.allTime.distanceMeters == 3000)
        #expect(totals.allTime.outings == 1)
        #expect(totals.monthsThisYear.reduce(0) { $0 + $1.distanceMeters } == 3000)
        #expect(totals.longest?.title == "Walked")
        #expect(totals.highest?.title == "Walked")
        #expect(totals.steepest?.title == "Walked")
    }
}
