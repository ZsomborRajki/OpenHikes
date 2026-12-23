//
//  LibraryHistoryRow.swift
//  OpenHikes
//
//  One activity in the library's *History*. The month is the section's header,
//  so the row says the day alone.
//
//  A walk whose trail is not in the library is drawn from its own row, under
//  the name and in the color ``WalkSummaryView`` gives a walk whose hike has
//  gone, so the row and the screen it opens agree.
//

import OpenHikesData
import SwiftUI

struct LibraryHistoryRow: View {
    let entry: LibraryHistory.Entry
    /// Names and colors the row. `nil` for a walk whose trail the library does
    /// not hold.
    let hike: Hike?
    /// The calendar the months were cut by, so a row's day is in the month it
    /// stands under.
    let calendar: Calendar

    @Environment(\.locale) private var locale

    var body: some View {
        let figures = LibraryHistoryRowFigures(entry: entry, calendar: calendar, locale: locale)
        let tint = hike?.tintOpaque ?? Self.trailLessTint
        TrailListRow(
            title: hike?.displayTitle ?? String(localized: "Hike"),
            subtitle: figures.subtitle,
            spokenSubtitle: figures.spokenSubtitle,
            coverage: entry.walk.map { TrailCoverage(fraction: $0.coveredFraction, tint: tint) },
            subtitleLines: Self.subtitleLines,
            identifier: Self.identifier
        ) {
            if let hike {
                HikeRowMark(hike: hike)
            } else {
                TrailLineTile(sketch: nil, tint: tint) {
                    TrailLineTileSymbol(systemName: Self.trailLessSymbol)
                }
            }
        }
    }

    private static let identifier = "history-row"
    /// Two, because in the side panel one line beside the ring cuts the time
    /// off.
    private static let subtitleLines = 2
    private static let trailLessTint = Color.green
    /// What a walk's own History leads its rows with (``HikeWalkHistory``).
    private static let trailLessSymbol = "figure.walk"
}
