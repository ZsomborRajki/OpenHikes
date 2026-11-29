//
//  TotalsMonthPlot.swift
//  OpenHikes
//
//  What *Totals*' month chart plots, worked out once for the figures and the
//  reader's language rather than once for every month a finger passes over
//  (#1723).
//
//  A finger on the chart selects the month under it, and all that changes
//  for the chart is that every other month dims: the readout over it says
//  the rest (``TotalsDistanceReadout``). The columns, the name under each,
//  the bars, what each bar is read aloud as and whether there is anything
//  to plot at all are the same for every month. The chart's body worked all
//  of it out again for each month it was drawn for, formatting a name for
//  every column and a month and a distance for every bar while the finger
//  moved. So it is worked out here, from the two inputs it has, and the
//  card makes it only when one of them changes (``TotalsDistanceCard``).
//
//  A value, so what the chart draws is asserted without a chart: which
//  months have a column and which a bar, what tells apart two columns the
//  axis names with one letter, and what each bar says.
//

import Foundation

nonisolated struct TotalsMonthPlot: Equatable, Sendable {
    /// One month of one year.
    struct Bar: Identifiable, Equatable, Sendable {
        /// The ``LibraryTotals/Month/chartKey`` of the column it stands in.
        /// The x axis is categorical, so a column needs a value of its own —
        /// the one-letter names are not: January, June and July would share
        /// a single "J" column.
        let column: String
        /// The name of the year it is, which is also the series it is drawn
        /// in.
        let series: String
        /// How far was walked, in the chart's ``TotalsMonthPlot/unit``.
        let value: Double
        /// The month named in full from its own span, as it is read aloud
        /// beside its year: a Hebrew leap year's seventh month is Adar II,
        /// and a common year's Adar.
        let spokenMonth: String
        /// How far was walked, as it is read aloud.
        let spokenDistance: String

        var id: String { "\(series)-\(column)" }
    }

    /// The name of this year's series and of last year's: the years'
    /// names (``LibraryTotals/yearName``).
    let thisYear: String
    let lastYear: String
    /// Whether last year has bars — see ``LibraryTotals/hasLastYear``.
    let showsLastYear: Bool
    /// What the bars are plotted in, and the axis is labeled in.
    let unit: UnitLength
    /// Column by column, last year's bar first so that it stands on the
    /// leading side of this year's.
    let bars: [Bar]
    /// What the axis prints under each column, by its key, which only has
    /// to fit: the narrow name of this year's month where it has one.
    let columnLabels: [String: String]
    /// Whether no bar is above nothing, which leaves Swift Charts no axis to
    /// round.
    let isEmpty: Bool

    /// - Parameter locale: The language the months are named in, and whose
    ///   roads say which unit the chart is in.
    init(totals: LibraryTotals, locale: Locale) {
        let pairsYears = totals.hasLastYear
        let chartUnit = TotalsFormat.chartUnit(in: locale)
        func bar(_ month: LibraryTotals.MonthDistance?, in column: String, of series: String) -> Bar? {
            month.map { month in
                Bar(
                    column: column,
                    series: series,
                    value: TotalsFormat.chartValue(month.distanceMeters, in: chartUnit),
                    spokenMonth: totals.name(of: month, width: .wide, locale: locale),
                    spokenDistance: TotalsFormat.distance(month.distanceMeters)
                )
            }
        }
        var drawn: [Bar] = []
        var labels: [String: String] = [:]
        for months in totals.monthColumns {
            // Every month either year has, or only this year's for a hiker
            // with no last year: a month only last year had would be a
            // column with nothing ever in it.
            guard let named = months.thisYear ?? (pairsYears ? months.lastYear : nil) else { continue }
            let column = months.month.chartKey
            labels[column] = totals.name(of: named, width: .narrow, locale: locale)
            if pairsYears, let previous = bar(months.lastYear, in: column, of: totals.previousYearName) {
                drawn.append(previous)
            }
            if let current = bar(months.thisYear, in: column, of: totals.yearName) {
                drawn.append(current)
            }
        }
        thisYear = totals.yearName
        lastYear = totals.previousYearName
        showsLastYear = pairsYears
        unit = chartUnit
        bars = drawn
        columnLabels = labels
        isEmpty = !drawn.contains { $0.value > 0 }
    }
}
