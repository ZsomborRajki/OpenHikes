//
//  TotalsMonthPlotTests.swift
//  OpenHikesTests
//
//  What *Totals*' month chart plots, worked out once for the figures and the
//  language rather than for each month under a finger (#1723). The chart's
//  body used to work it out, and nothing asserted it there: which months
//  have a column, which a bar, what tells two columns the axis names with
//  one letter apart, and what each bar is read aloud as.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Totals month plot")
struct TotalsMonthPlotTests {
    private static let english = Locale(identifier: "en_US")
    private static let german = Locale(identifier: "de_DE")

    @Test("two years draw a column a month, last year's bar before this year's")
    func twoYearsSideBySide() throws {
        let totals = try TotalsFixture.twoYears()
        let plot = TotalsMonthPlot(totals: totals, locale: Self.english)
        #expect(plot.showsLastYear)
        #expect(plot.thisYear == "2026")
        #expect(plot.lastYear == "2025")
        #expect(plot.columnLabels.count == 12)
        #expect(plot.bars.count == 24)
        let columns = totals.monthColumns.map(\.month.chartKey)
        #expect(plot.bars.map(\.column) == columns.flatMap { [$0, $0] })
        #expect(plot.bars.map(\.series) == Array(repeating: ["2025", "2026"], count: 12).flatMap(\.self))
        #expect(Set(plot.bars.map(\.id)).count == plot.bars.count)
    }

    @Test("a first year draws its own months alone, with no bars of nothing beside them")
    func firstYearAlone() throws {
        let totals = try TotalsFixture.twoYears(lastYearMeters: nil)
        let plot = TotalsMonthPlot(totals: totals, locale: Self.english)
        #expect(!plot.showsLastYear)
        #expect(plot.bars.count == 12)
        #expect(plot.bars.allSatisfy { $0.series == "2026" })
    }

    @Test("a bar is plotted in the unit the reader's roads are signed in, and read aloud in full")
    func barsInTheReadersUnit() throws {
        let totals = try TotalsFixture.twoYears()
        let march = try TotalsFixture.key(ofMonth: 3, in: totals)

        let inEnglish = TotalsMonthPlot(totals: totals, locale: Self.english)
        #expect(inEnglish.unit == .miles)
        let thisMarch = try #require(inEnglish.bars.first { $0.column == march && $0.series == "2026" })
        #expect(thisMarch.value.isApproximatelyEqual(to: 4000 / 1609.344, absoluteTolerance: 1e-9))
        #expect(thisMarch.spokenMonth == "March")
        #expect(thisMarch.spokenDistance == "2.5 miles")
        let lastMarch = try #require(inEnglish.bars.first { $0.column == march && $0.series == "2025" })
        #expect(lastMarch.spokenDistance == TotalsFormat.spokenDistance(500, locale: Self.english))

        let inGerman = TotalsMonthPlot(totals: totals, locale: Self.german)
        #expect(inGerman.unit == .kilometers)
        let germanMarch = try #require(inGerman.bars.first { $0.column == march && $0.series == "2026" })
        #expect(germanMarch.value.isApproximatelyEqual(to: 4, absoluteTolerance: 1e-9))
        #expect(germanMarch.spokenMonth == "März")
        #expect(germanMarch.spokenDistance == "4 Kilometer")
    }

    /// The axis names a month with one letter, and January, June and July
    /// are all "J" in English: the column is the month, not its name.
    @Test("months the axis names with one letter keep a column each")
    func oneLetterNames() throws {
        let totals = try TotalsFixture.twoYears()
        let plot = TotalsMonthPlot(totals: totals, locale: Self.english)
        let january = try TotalsFixture.key(ofMonth: 1, in: totals)
        let june = try TotalsFixture.key(ofMonth: 6, in: totals)
        let july = try TotalsFixture.key(ofMonth: 7, in: totals)
        #expect(plot.columnLabels[january] == "J")
        #expect(plot.columnLabels[june] == "J")
        #expect(plot.columnLabels[july] == "J")
        #expect(Set([january, june, july]).count == 3)
    }

    /// 5787 is a Hebrew leap year, with an Adar I that 5786 skips, and its
    /// seventh month is Adar II where 5786's is Adar.
    @Test("a Hebrew leap year has thirteen columns, and each bar is named from its own year's month")
    func hebrewLeapYear() throws {
        let hebrew = Calendar.fixed(.hebrew)
        let totals = try LibraryTotals(
            hikes: [
                .hike(on: hebrew.day(5787, 6, 10), meters: 200),
                .hike(on: hebrew.day(5787, 7, 10), meters: 300),
                .hike(on: hebrew.day(5786, 7, 10), meters: 500),
            ],
            walks: [],
            asOf: hebrew.day(5787, 8, 1),
            calendar: hebrew
        )
        let plot = TotalsMonthPlot(totals: totals, locale: Self.english)
        #expect(plot.columnLabels.count == 13)

        let adarI = try TotalsFixture.key(ofMonth: 6, in: totals)
        let adarIBars = plot.bars.filter { $0.column == adarI }
        #expect(adarIBars.map(\.series) == ["5787"])
        #expect(adarIBars.map(\.spokenMonth) == ["Adar I"])

        let seventh = try TotalsFixture.key(ofMonth: 7, in: totals)
        let seventhBars = plot.bars.filter { $0.column == seventh }
        #expect(seventhBars.map(\.series) == ["5786", "5787"])
        #expect(seventhBars.map(\.spokenMonth) == ["Adar", "Adar II"])
    }

    /// 5784 was a leap year and 5785 is not: a first year in 5785 has no
    /// column for an Adar I nothing could ever have been walked in.
    @Test("a month only last year had has no column when there is no last year")
    func monthOnlyLastYearHad() throws {
        let hebrew = Calendar.fixed(.hebrew)
        let walk = try LibraryHikeFacts.hike(on: hebrew.day(5785, 7, 10), meters: 300)
        let asOf = try hebrew.day(5785, 8, 1)
        let firstYear = LibraryTotals(hikes: [walk], walks: [], asOf: asOf, calendar: hebrew)
        #expect(firstYear.monthColumns.count == 13)
        #expect(TotalsMonthPlot(totals: firstYear, locale: Self.english).columnLabels.count == 12)

        let lastYearsAdarI = try LibraryHikeFacts.hike(on: hebrew.day(5784, 6, 10), meters: 100)
        let secondYear = LibraryTotals(hikes: [walk, lastYearsAdarI], walks: [], asOf: asOf, calendar: hebrew)
        let plot = TotalsMonthPlot(totals: secondYear, locale: Self.english)
        #expect(plot.columnLabels.count == 13)
        let adarI = try TotalsFixture.key(ofMonth: 6, in: secondYear)
        #expect(plot.bars.filter { $0.column == adarI }.map(\.series) == ["5784"])
    }

    /// A library whose outings are all older than last year still has a
    /// year to chart, of nothing: Swift Charts rounds no axis for that.
    @Test("a year of nothing is empty, and a year with a hike is not")
    func emptiness() throws {
        let gregorian = Calendar.fixed(.gregorian)
        let asOf = try gregorian.day(2026, 6, 1)
        let old = try LibraryHikeFacts.hike(on: gregorian.day(2019, 4, 1), meters: 3000)
        let nothing = LibraryTotals(hikes: [old], walks: [], asOf: asOf, calendar: gregorian)
        let empty = TotalsMonthPlot(totals: nothing, locale: Self.english)
        #expect(empty.isEmpty)
        #expect(empty.bars.count == 12)

        #expect(try !TotalsMonthPlot(totals: TotalsFixture.twoYears(), locale: Self.english).isEmpty)
    }
}
