//
//  TotalsMonthPlot.swift
//  OpenHikes
//
//  What *Totals*' month chart plots, worked out once for the figures and the
//  reader's language, and never for each month a finger passes over. A finger
//  only dims the other months, and formatting a name for every column and a
//  distance for every bar while it moves would be work for nothing.
//
//  A value, so what the chart draws is asserted without a chart.
//

import Foundation

nonisolated struct TotalsMonthPlot: Equatable, Sendable {
    struct Bar: Identifiable, Equatable, Sendable {
        /// A ``LibraryTotals/Month/chartKey``. The x axis is categorical, and
        /// by their one-letter names January, June and July would share a
        /// column.
        let column: String
        /// The name of its year.
        let series: String
        /// In the chart's ``TotalsMonthPlot/unit``.
        let value: Double
        /// The month named in full.
        let spokenMonth: String
        let spokenDistance: String

        var id: String { "\(series)-\(column)" }
    }

    /// The two series' names: ``LibraryTotals/yearName`` and last year's.
    let thisYear: String
    let lastYear: String
    let showsLastYear: Bool
    /// What the bars are plotted in, and the axis is labeled in.
    let unit: UnitLength
    /// Column by column, last year's bar first so that it stands on the leading
    /// side of this year's.
    let bars: [Bar]
    /// What the axis prints under each column, by its key: the narrow name of
    /// this year's month where it has one.
    let columnLabels: [String: String]
    /// Whether no bar is above nothing, which leaves Swift Charts no axis to
    /// round.
    let isEmpty: Bool

    /// - Parameter locale: What the months are named in, and whose roads say
    ///   which unit the chart is in.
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
                    spokenDistance: TotalsFormat.spokenDistance(month.distanceMeters, locale: locale)
                )
            }
        }
        var drawn: [Bar] = []
        var labels: [String: String] = [:]
        for months in totals.monthColumns {
            // With no last year, a month only that one had would be a column
            // with nothing ever in it.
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
