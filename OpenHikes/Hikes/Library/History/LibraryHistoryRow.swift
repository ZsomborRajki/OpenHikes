//
//  LibraryHistoryRow.swift
//  OpenHikes
//
//  One activity in the library's *History*: the trail's line, its name, then
//  the day, how far and how long. A walk along a saved trail ends with the
//  ring its trail's own History leads it with, so a row reads at a glance as
//  part of a trail or the whole of a recording.
//
//  The month is the section's header, so the row says the day alone. What it
//  says is ``LibraryHistoryRowFigures``'.
//

import OpenHikesData
import SwiftUI

struct LibraryHistoryRow: View {
    let entry: LibraryHistory.Entry
    /// The hike as it is now, which names and colours the row.
    let hike: Hike
    /// The calendar the history's months were cut by, so a row's day is in
    /// the month it stands under.
    let calendar: Calendar

    @Environment(\.locale) private var locale

    var body: some View {
        let figures = LibraryHistoryRowFigures(entry: entry, calendar: calendar, locale: locale)
        TrailListRow(
            title: hike.displayTitle,
            subtitle: figures.subtitle,
            spokenSubtitle: figures.spokenSubtitle,
            coverage: entry.walk.map { TrailCoverage(fraction: $0.coveredFraction, tint: hike.tintOpaque) },
            subtitleLines: Self.subtitleLines,
            identifier: Self.identifier
        ) {
            HikeRowMark(hike: hike)
        }
    }

    private static let identifier = "history-row"
    /// Two, so the day, the distance and the time are all read in the side
    /// panel, where one line beside the ring cuts the time off.
    private static let subtitleLines = 2
}
