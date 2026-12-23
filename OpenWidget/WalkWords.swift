//
//  WalkWords.swift
//  OpenWidget
//
//  The sentences about a walk that more than one surface says: how much is
//  left, when it arrives, that it is over, and how much of the trail is done.
//  Written once, so the two Home Screen widgets and the Live Activity are one
//  wording in every language, and one entry each in the catalog.
//

import Foundation
import OpenHikesShared

nonisolated enum WalkWords {
    static var finished: String { String(localized: "Finished") }

    /// "28 min left", or "1.0 km left": `figure` is a time or a distance.
    static func left(_ figure: String) -> String {
        String(localized: "stats.left", defaultValue: "\(figure) left")
    }

    /// "arrive about 16:40".
    static func arrival(_ arrival: Date, locale: Locale) -> String {
        String(localized: "stats.arrival", defaultValue: "arrive about \(clockTime(arrival, locale: locale))")
    }

    /// "62 percent hiked" of a walk, or "62 percent complete" of a plain
    /// follow, for VoiceOver, which reads a bare "62%" as it pleases. The
    /// number is taken from the fraction, never by trimming the sign off the
    /// drawn figure, which is the locale's own spelling: German puts a
    /// no-break space before the sign, and Arabic writes its own digits.
    static func percentage(_ fraction: Double, walking: Bool) -> String {
        let value = String(WidgetFormat.wholePercent(fraction))
        if walking { return String(localized: "\(value) percent hiked") }
        return String(localized: "\(value) percent complete")
    }

    /// The time of day alone, for a place with room for no words.
    static func clockTime(_ date: Date, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }
}
