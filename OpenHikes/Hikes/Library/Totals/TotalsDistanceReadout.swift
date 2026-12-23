//
//  TotalsDistanceReadout.swift
//  OpenHikes
//
//  What stands over *Totals*' month chart: the two years' distances, or, with a
//  finger on the chart, those of the month under it. A value, so that what the
//  figures say is asserted without a chart.
//
//  Each figure keeps its year's name with a finger on the chart, because the
//  name is what says which figure is which year's. The month is named once,
//  beside the card's heading.
//

import Foundation

nonisolated struct TotalsDistanceReadout: Equatable, Sendable {
    struct Side: Equatable, Sendable {
        /// The year's name, whatever is selected.
        let label: String
        /// `nil` for a month this year does not have.
        let meters: Double?
    }

    /// The month under the finger, named in full, or `nil` for the whole year.
    /// From this year's month where it has one, as the chart's axis names the
    /// column.
    let month: String?
    let thisYear: Side
    /// `nil` when nothing was walked last year.
    let lastYear: Side?

    /// - Parameter selectedKey: The ``LibraryTotals/Month/chartKey`` under the
    ///   finger. `nil`, or a key that is no month of either year, reads as the
    ///   whole year.
    init(totals: LibraryTotals, selectedKey: String?, locale: Locale) {
        let column = selectedKey.flatMap { key in
            totals.monthColumns.first { $0.month.chartKey == key }
        }
        guard let column, let named = column.thisYear ?? column.lastYear else {
            month = nil
            thisYear = Side(label: totals.yearName, meters: totals.thisYear.distanceMeters)
            lastYear = totals.hasLastYear
                ? Side(label: totals.previousYearName, meters: totals.lastYear.distanceMeters)
                : nil
            return
        }
        month = totals.name(of: named, width: .wide, locale: locale)
        thisYear = Side(label: totals.yearName, meters: column.thisYear?.distanceMeters)
        lastYear = totals.hasLastYear
            ? Side(label: totals.previousYearName, meters: column.lastYear?.distanceMeters)
            : nil
    }
}
