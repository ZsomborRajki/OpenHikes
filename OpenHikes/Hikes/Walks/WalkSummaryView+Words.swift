//
//  WalkSummaryView+Words.swift
//  OpenHikes
//
//  What a walk's summary says in words that are worked out: what the walk
//  left of the trail, the hours it ran over, and a length. Apart from the
//  screen, which is body code, so that suites can hold them.
//

import Foundation

extension WalkSummaryView {
    /// The part of the trail a walk did not cover, or `nil` when it left none.
    /// Under a meter is none: the formatter would print it as zero.
    nonisolated static func leftUnhiked(_ uncoveredMeters: Double) -> Double? {
        uncoveredMeters >= 1 ? uncoveredMeters : nil
    }

    /// "08:12 – 10:44", with the days as well once it ended on another than it
    /// began on.
    nonisolated static func hours(
        from start: Date,
        to end: Date,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = timeZone
        // A walk a clock put back ended before it began: its start alone,
        // through the same style, because a time formatted apart from it can
        // read "8:12" beside "08:12".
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
