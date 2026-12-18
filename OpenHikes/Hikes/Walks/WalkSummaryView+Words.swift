//
//  WalkSummaryView+Words.swift
//  OpenHikes
//
//  What a walk's summary says in words that are worked out rather than
//  written: what the walk left of the trail, the hours it ran over, and a
//  length.
//
//  Apart from the screen, which is body code that only the UI suites
//  evaluate: these are held by `WalkSummaryRemainderTests` and
//  `WalkSummaryHoursTests`.
//

import Foundation

extension WalkSummaryView {
    /// The part of the trail a walk did not cover, or `nil` when it left none.
    ///
    /// A walk that covered all of it used to say so anyway, as "0 m of the
    /// trail not hiked" under *100% Completed* — a sentence about nothing,
    /// which read like a bug. Under a metre is none: the formatter would print
    /// it as zero.
    nonisolated static func leftUnhiked(_ uncoveredMeters: Double) -> Double? {
        uncoveredMeters >= 1 ? uncoveredMeters : nil
    }

    /// The hours a walk ran over, for the line under its date: "08:12 –
    /// 10:44", with the days as well once it ended on another than it began
    /// on, where two times alone would read as a walk of an hour or two.
    nonisolated static func hours(
        from start: Date,
        to end: Date,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = timeZone
        // A walk a clock put back ended before it began: its start alone,
        // which is what the style prints for a stretch of no length. Through
        // the same style, because a time formatted apart from it is written
        // another way: "8:12" beside the "08:12" of a walk with two.
        let ended = max(start, end)
        let isOneDay = calendar.isDate(start, inSameDayAs: ended)
        return (start..<ended).formatted(
            Date.IntervalFormatStyle(
                date: isOneDay ? .omitted : .abbreviated,
                time: .shortened,
                locale: locale,
                calendar: calendar,
                timeZone: timeZone
            )
        )
    }

    nonisolated static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
}
