//
//  GPXImport+Time.swift
//  OpenHikes
//
//  How a GPX `<time>` is read.
//

import Foundation
import OpenHikesData

nonisolated extension GPXImport {
    /// GPX 1.1 says a `<time>` is UTC and carries a designator, but enough
    /// exporters write `2020-01-01T10:00:00`, with no `Z` and no offset, that
    /// refusing it would cost many hikes their duration, speeds and date.
    ///
    /// Such a time is read as the device's own, because an exporter that omits
    /// the designator is writing wall-clock time. It is tried last, because
    /// that style also accepts a time *with* a designator and ignores it.
    struct TimeReader {
        private let fractionalDateStrategy = Date.ISO8601FormatStyle(
            includingFractionalSeconds: true
        )
        private let dateStrategy = Date.ISO8601FormatStyle()
        private let localDateStrategy = Self.localStyle(includingFractionalSeconds: true)
        /// iOS 26's parser lets a style's fraction be left out of the string,
        /// and iOS 18's requires it, so below 26 only this one reads a
        /// whole-second time with no designator.
        private let localWholeSecondDateStrategy = Self.localStyle(includingFractionalSeconds: false)

        private static func localStyle(includingFractionalSeconds: Bool) -> Date.ISO8601FormatStyle {
            Date.ISO8601FormatStyle(timeZone: .autoupdatingCurrent)
                .year()
                .month()
                .day()
                .dateSeparator(.dash)
                .dateTimeSeparator(.standard)
                .time(includingFractionalSeconds: includingFractionalSeconds)
        }

        func date(from value: String) -> Date? {
            guard !value.isEmpty else { return nil }
            // Checked here, where the file's own time and every point's pass.
            return PlausibleTimestamp.validated(
                (try? fractionalDateStrategy.parse(value))
                    ?? (try? dateStrategy.parse(value))
                    ?? (try? localDateStrategy.parse(value))
                    ?? (try? localWholeSecondDateStrategy.parse(value))
            )
        }
    }
}
