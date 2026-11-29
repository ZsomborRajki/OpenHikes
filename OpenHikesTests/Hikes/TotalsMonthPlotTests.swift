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

    private static func calendar(_ identifier: Calendar.Identifier) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = .gmt
        return calendar
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, in calendar: Calendar) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }

    private static func hike(on date: Date, meters: Double) -> LibraryHikeFacts {
        LibraryHikeFacts(
            hikeID: UUID(),
            title: "Walk",
            date: date,
            distanceMeters: meters,
            climbMeters: 0,
            highestMeters: nil,
            movingSeconds: 3600,
            clock: DateInterval(start: date, duration: 3600),
            isFromCommunity: false
        )
    }

    /// March and May of 2026, and March of 2025 when `lastYearMeters` is
    /// given, summed in June 2026.
    private static func twoYears(lastYearMeters: Double? = 500) throws -> LibraryTotals {
        let gregorian = calendar(.gregorian)
        var hikes = try [
            hike(on: date(2026, 3, 10, in: gregorian), meters: 4000),
            hike(on: date(2026, 5, 2, in: gregorian), meters: 2500),
        ]
        if let lastYearMeters {
            try hikes.append(hike(on: date(2025, 3, 20, in: gregorian), meters: lastYearMeters))
        }
        return try LibraryTotals(
            hikes: hikes, walks: [], asOf: date(2026, 6, 1, in: gregorian), calendar: gregorian
        )
    }

    private static func key(ofMonth number: Int, in totals: LibraryTotals) throws -> String {
        try #require(totals.monthColumns.first { $0.month.number == number }).month.chartKey
    }

    @Test("two years draw a column a month, last year's bar before this year's")
    func twoYearsSideBySide() throws {
        let totals = try Self.twoYears()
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
        let totals = try Self.twoYears(lastYearMeters: nil)
        let plot = TotalsMonthPlot(totals: totals, locale: Self.english)
        #expect(!plot.showsLastYear)
        #expect(plot.bars.count == 12)
        #expect(plot.bars.allSatisfy { $0.series == "2026" })
    }

    @Test("a bar is plotted in the unit the reader's roads are signed in, and read aloud in full")
    func barsInTheReadersUnit() throws {
        let totals = try Self.twoYears()
        let march = try Self.key(ofMonth: 3, in: totals)

        let inEnglish = TotalsMonthPlot(totals: totals, locale: Self.english)
        #expect(inEnglish.unit == .miles)
        let thisMarch = try #require(inEnglish.bars.first { $0.column == march && $0.series == "2026" })
        #expect(thisMarch.value.isApproximatelyEqual(to: 4000 / 1609.344, absoluteTolerance: 1e-9))
        #expect(thisMarch.spokenMonth == "March")
        #expect(thisMarch.spokenDistance == TotalsFormat.distance(4000))
        let lastMarch = try #require(inEnglish.bars.first { $0.column == march && $0.series == "2025" })
        #expect(lastMarch.spokenDistance == TotalsFormat.distance(500))

        let inGerman = TotalsMonthPlot(totals: totals, locale: Self.german)
        #expect(inGerman.unit == .kilometers)
        let germanMarch = try #require(inGerman.bars.first { $0.column == march && $0.series == "2026" })
        #expect(germanMarch.value.isApproximatelyEqual(to: 4, absoluteTolerance: 1e-9))
        #expect(germanMarch.spokenMonth == "März")
    }

    /// The axis names a month with one letter, and January, June and July
    /// are all "J" in English: the column is the month, not its name.
    @Test("months the axis names with one letter keep a column each")
    func oneLetterNames() throws {
        let totals = try Self.twoYears()
        let plot = TotalsMonthPlot(totals: totals, locale: Self.english)
        let january = try Self.key(ofMonth: 1, in: totals)
        let june = try Self.key(ofMonth: 6, in: totals)
        let july = try Self.key(ofMonth: 7, in: totals)
        #expect(plot.columnLabels[january] == "J")
        #expect(plot.columnLabels[june] == "J")
        #expect(plot.columnLabels[july] == "J")
        #expect(Set([january, june, july]).count == 3)
    }

    /// 5787 is a Hebrew leap year, with an Adar I that 5786 skips, and its
    /// seventh month is Adar II where 5786's is Adar.
    @Test("a Hebrew leap year has thirteen columns, and each bar is named from its own year's month")
    func hebrewLeapYear() throws {
        let hebrew = Self.calendar(.hebrew)
        let totals = try LibraryTotals(
            hikes: [
                Self.hike(on: Self.date(5787, 6, 10, in: hebrew), meters: 200),
                Self.hike(on: Self.date(5787, 7, 10, in: hebrew), meters: 300),
                Self.hike(on: Self.date(5786, 7, 10, in: hebrew), meters: 500),
            ],
            walks: [],
            asOf: Self.date(5787, 8, 1, in: hebrew),
            calendar: hebrew
        )
        let plot = TotalsMonthPlot(totals: totals, locale: Self.english)
        #expect(plot.columnLabels.count == 13)

        let adarI = try Self.key(ofMonth: 6, in: totals)
        let adarIBars = plot.bars.filter { $0.column == adarI }
        #expect(adarIBars.map(\.series) == ["5787"])
        #expect(adarIBars.map(\.spokenMonth) == ["Adar I"])

        let seventh = try Self.key(ofMonth: 7, in: totals)
        let seventhBars = plot.bars.filter { $0.column == seventh }
        #expect(seventhBars.map(\.series) == ["5786", "5787"])
        #expect(seventhBars.map(\.spokenMonth) == ["Adar", "Adar II"])
    }

    /// 5784 was a leap year and 5785 is not: a first year in 5785 has no
    /// column for an Adar I nothing could ever have been walked in.
    @Test("a month only last year had has no column when there is no last year")
    func monthOnlyLastYearHad() throws {
        let hebrew = Self.calendar(.hebrew)
        let walk = try Self.hike(on: Self.date(5785, 7, 10, in: hebrew), meters: 300)
        let asOf = try Self.date(5785, 8, 1, in: hebrew)
        let firstYear = LibraryTotals(hikes: [walk], walks: [], asOf: asOf, calendar: hebrew)
        #expect(firstYear.monthColumns.count == 13)
        #expect(TotalsMonthPlot(totals: firstYear, locale: Self.english).columnLabels.count == 12)

        let lastYearsAdarI = try Self.hike(on: Self.date(5784, 6, 10, in: hebrew), meters: 100)
        let secondYear = LibraryTotals(hikes: [walk, lastYearsAdarI], walks: [], asOf: asOf, calendar: hebrew)
        let plot = TotalsMonthPlot(totals: secondYear, locale: Self.english)
        #expect(plot.columnLabels.count == 13)
        let adarI = try Self.key(ofMonth: 6, in: secondYear)
        #expect(plot.bars.filter { $0.column == adarI }.map(\.series) == ["5784"])
    }

    /// A library whose outings are all older than last year still has a
    /// year to chart, of nothing: Swift Charts rounds no axis for that.
    @Test("a year of nothing is empty, and a year with a hike is not")
    func emptiness() throws {
        let gregorian = Self.calendar(.gregorian)
        let asOf = try Self.date(2026, 6, 1, in: gregorian)
        let old = try Self.hike(on: Self.date(2019, 4, 1, in: gregorian), meters: 3000)
        let nothing = LibraryTotals(hikes: [old], walks: [], asOf: asOf, calendar: gregorian)
        let empty = TotalsMonthPlot(totals: nothing, locale: Self.english)
        #expect(empty.isEmpty)
        #expect(empty.bars.count == 12)

        #expect(try !TotalsMonthPlot(totals: Self.twoYears(), locale: Self.english).isEmpty)
    }
}
