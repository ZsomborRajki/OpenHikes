//
//  LibraryHistoryRowFigures.swift
//  OpenHikes
//
//  What a row of the library's *History* says under its trail's name: the
//  day, how far and how long, and for a walk along a saved trail how much of
//  it was covered. Apart from ``LibraryHistoryRow``, which only draws it, so
//  the words can be asserted without a view.
//

import Foundation
import OpenHikesData
import OpenHikesShared

/// What a history row says under its title, drawn and spoken.
///
/// A value of its own so the words can be asserted without a view: the drawn
/// line is shorthand, a weekday, a middle dot and an abbreviated duration,
/// and the spoken one is the same figures in words.
nonisolated struct LibraryHistoryRowFigures {
    let entry: LibraryHistory.Entry
    let calendar: Calendar
    let locale: Locale

    /// "Sat 12 · 8.2 km · 2h 10m". An activity with no time says none.
    var subtitle: String {
        let day = entry.date.formatted(dateStyle.weekday(.abbreviated).day())
        let length = distance.formatted(.measurement(width: .abbreviated, usage: .road).locale(locale))
        var parts = [day, length]
        if entry.seconds > 0 { parts.append(HikeFormat.duration(entry.seconds)) }
        return parts.joined(separator: " · ")
    }

    /// The same, in words, and with how much of its trail a walk covered:
    /// the ring is hidden from VoiceOver, as every row's mark is.
    var spokenSubtitle: String {
        let day = entry.date.formatted(dateStyle.weekday(.wide).day().month(.wide).year())
        let length = distance.formatted(.measurement(width: .wide, usage: .road).locale(locale))
        var parts = [day, length]
        if entry.seconds > 0 { parts.append(HikeFormat.spokenDuration(entry.seconds)) }
        if let walk = entry.walk {
            let percent = WidgetFormat.wholePercent(walk.coveredFraction)
            parts.append(String(localized: "\(percent) percent hiked", locale: locale))
        }
        return parts.joined(separator: ", ")
    }

    private var distance: Measurement<UnitLength> {
        Measurement(value: entry.distanceMeters, unit: .meters)
    }

    private var dateStyle: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}
