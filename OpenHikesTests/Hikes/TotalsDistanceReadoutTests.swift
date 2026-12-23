//
//  TotalsDistanceReadoutTests.swift
//  OpenHikesTests
//
//  The figures over *Totals*' month chart: the year, and last year beside
//  it, or the month under a finger in each. What they must never do is hold
//  a first year against a year of nothing, write a month a year does not
//  have as a month nothing was walked in, or name a year one way with a
//  finger on the chart and another without.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Totals distance readout")
struct TotalsDistanceReadoutTests {
    private typealias Side = TotalsDistanceReadout.Side

    private static let english = Locale(identifier: "en_US")

    @Test("with no finger on the chart, each year reads its whole distance under its own name")
    func wholeYears() throws {
        let readout = try TotalsDistanceReadout(
            totals: TotalsFixture.twoYears(), selectedKey: nil, locale: Self.english
        )
        #expect(readout.month == nil)
        #expect(readout.thisYear == Side(label: "2026", meters: 6500))
        #expect(readout.lastYear == Side(label: "2025", meters: 500))
    }

    @Test("a first year reads alone, with no year of nothing beside it")
    func firstYear() throws {
        let totals = try TotalsFixture.twoYears(lastYearMeters: nil)
        #expect(!totals.hasLastYear)
        let readout = TotalsDistanceReadout(totals: totals, selectedKey: nil, locale: Self.english)
        #expect(readout.thisYear == Side(label: "2026", meters: 6500))
        #expect(readout.lastYear == nil)

        let march = try TotalsDistanceReadout(
            totals: totals, selectedKey: TotalsFixture.key(ofMonth: 3, in: totals), locale: Self.english
        )
        #expect(march.month == "March")
        #expect(march.thisYear == Side(label: "2026", meters: 4000))
        #expect(march.lastYear == nil)
    }

    @Test("a finger on a month reads that month in each year, and names it once")
    func selectedMonth() throws {
        let totals = try TotalsFixture.twoYears()
        let readout = try TotalsDistanceReadout(
            totals: totals, selectedKey: TotalsFixture.key(ofMonth: 3, in: totals), locale: Self.english
        )
        #expect(readout.month == "March")
        #expect(readout.thisYear == Side(label: "2026", meters: 4000))
        #expect(readout.lastYear == Side(label: "2025", meters: 500))
    }

    /// December 2026 has not come by June, and still has its bar: its
    /// figure is nothing walked, which is a figure.
    @Test("a month nothing was walked in reads as nothing walked, in both years")
    func emptyMonth() throws {
        let totals = try TotalsFixture.twoYears()
        let readout = try TotalsDistanceReadout(
            totals: totals, selectedKey: TotalsFixture.key(ofMonth: 12, in: totals), locale: Self.english
        )
        #expect(readout.month == "December")
        #expect(readout.thisYear == Side(label: "2026", meters: 0))
        #expect(readout.lastYear == Side(label: "2025", meters: 0))
    }

    @Test("the month is named in the reader's language")
    func monthInTheReadersLanguage() throws {
        let totals = try TotalsFixture.twoYears()
        let readout = try TotalsDistanceReadout(
            totals: totals, selectedKey: TotalsFixture.key(ofMonth: 3, in: totals), locale: Locale(identifier: "de_DE")
        )
        #expect(readout.month == "März")
    }

    /// The review of #1695. A Chinese year is numbered within its cycle of
    /// sixty, and the screen heads it "43". Asked for a month with its
    /// year, Foundation writes the Gregorian year the month falls in, so
    /// the figure named "43" read "Mo11 2026" under a finger: another year
    /// by its name. Every calendar is held to it here, since the rule is
    /// that a year has one name and not that Chinese years are special.
    @Test(
        "a year is named the same with a finger on the chart as without, in every calendar",
        arguments: [
            Calendar.Identifier.gregorian, .chinese, .hebrew, .japanese, .buddhist,
            .ethiopicAmeteMihret, .persian, .islamicUmmAlQura, .indian, .republicOfChina,
        ]
    )
    func yearNamesHoldUnderAFinger(identifier: Calendar.Identifier) throws {
        let calendar = Calendar.fixed(identifier)
        let now = try Calendar.fixed(.gregorian).day(2026, 11, 28)
        let yearAgo = try #require(calendar.date(byAdding: .year, value: -1, to: now))
        let totals = LibraryTotals(
            hikes: [.hike(on: now, meters: 3000), .hike(on: yearAgo, meters: 2000)],
            walks: [],
            asOf: now,
            calendar: calendar
        )
        let whole = TotalsDistanceReadout(totals: totals, selectedKey: nil, locale: Self.english)
        #expect(whole.thisYear.label == totals.yearName)
        #expect(whole.lastYear?.label == totals.previousYearName)
        #expect(totals.yearName != totals.previousYearName)
        for column in totals.monthColumns {
            let touched = TotalsDistanceReadout(
                totals: totals, selectedKey: column.month.chartKey, locale: Self.english
            )
            #expect(touched.thisYear.label == whole.thisYear.label)
            #expect(touched.lastYear?.label == whole.lastYear?.label)
            #expect(touched.month?.isEmpty == false)
        }
    }

    @Test("a Chinese year keeps its cycle's number under a finger, where a date style wrote the Gregorian year")
    func chineseYearUnderAFinger() throws {
        let chinese = Calendar.fixed(.chinese)
        let now = try Calendar.fixed(.gregorian).day(2026, 11, 28)
        let totals = try LibraryTotals(
            hikes: [
                .hike(on: now, meters: 3000),
                .hike(on: #require(chinese.date(byAdding: .year, value: -1, to: now)), meters: 2000),
            ],
            walks: [],
            asOf: now,
            calendar: chinese
        )
        let key = try #require(totals.monthsThisYear.first { $0.distanceMeters > 0 }).month.chartKey
        let touched = TotalsDistanceReadout(totals: totals, selectedKey: key, locale: Self.english)
        #expect(touched.thisYear == Side(label: "43", meters: 3000))
        #expect(touched.lastYear == Side(label: "42", meters: 2000))
        #expect(touched.month?.contains("2026") == false)
    }

    /// 5787 is a Hebrew leap year and has an Adar I, Foundation's month 6,
    /// which 5786 skips. Under a finger on it, last year has no month to
    /// read: no figure, under its year all the same.
    @Test("a month only one of the years has reads as no figure in the other")
    func monthOneYearLacks() throws {
        let hebrew = Calendar.fixed(.hebrew)
        let totals = try LibraryTotals(
            hikes: [
                .hike(on: hebrew.day(5787, 6, 10), meters: 200),
                .hike(on: hebrew.day(5786, 7, 10), meters: 500),
            ],
            walks: [],
            asOf: hebrew.day(5787, 8, 1),
            calendar: hebrew
        )
        let readout = try TotalsDistanceReadout(
            totals: totals, selectedKey: TotalsFixture.key(ofMonth: 6, in: totals), locale: Self.english
        )
        #expect(readout.month == "Adar I")
        #expect(readout.thisYear == Side(label: "5787", meters: 200))
        #expect(readout.lastYear == Side(label: "5786", meters: nil))
    }

    /// One number, two months: Foundation's 7 is Adar II in the leap year
    /// 5787 and Adar in 5786. The column is named as the chart's axis names
    /// it, from this year's month.
    @Test("a month the two years call differently is named as this year calls it")
    func monthNamedFromThisYear() throws {
        let hebrew = Calendar.fixed(.hebrew)
        let totals = try LibraryTotals(
            hikes: [
                .hike(on: hebrew.day(5787, 7, 10), meters: 300),
                .hike(on: hebrew.day(5786, 7, 10), meters: 500),
            ],
            walks: [],
            asOf: hebrew.day(5787, 8, 1),
            calendar: hebrew
        )
        let readout = try TotalsDistanceReadout(
            totals: totals, selectedKey: TotalsFixture.key(ofMonth: 7, in: totals), locale: Self.english
        )
        #expect(readout.month == "Adar II")
        #expect(readout.thisYear.meters == 300)
        #expect(readout.lastYear?.meters == 500)
    }

    @Test("a selection that names no month of either year reads as the whole year")
    func unknownKey() throws {
        let totals = try TotalsFixture.twoYears()
        let whole = TotalsDistanceReadout(totals: totals, selectedKey: nil, locale: Self.english)
        #expect(TotalsDistanceReadout(totals: totals, selectedKey: "40-false", locale: Self.english) == whole)
    }
}
