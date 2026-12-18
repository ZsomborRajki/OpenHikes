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
//  ## A walk with no trail
//
//  A walk can be in the library before its trail is (`LibraryHistory.swift`).
//  Its row is drawn from what the walk's own row says: the figures and the
//  ring, under the name and in the colour its summary gives a walk whose
//  hike has gone (``WalkSummaryView``), with a walker where the line would
//  be. The trail arriving draws the row as any other.
//

import OpenHikesData
import SwiftUI

struct LibraryHistoryRow: View {
    let entry: LibraryHistory.Entry
    /// The hike as it is now, which names and colours the row, or `nil` for
    /// a walk whose trail the library does not hold.
    let hike: Hike?
    /// The calendar the history's months were cut by, so a row's day is in
    /// the month it stands under.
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
    /// Two, so the day, the distance and the time are all read in the side
    /// panel, where one line beside the ring cuts the time off.
    private static let subtitleLines = 2
    /// The colour ``WalkSummaryView`` gives a walk whose hike has gone, so
    /// the row and the screen it opens are one colour.
    private static let trailLessTint = Color.green
    /// What a walk's own History leads its rows with (``HikeWalkHistory``).
    private static let trailLessSymbol = "figure.walk"
}
