//
//  WalkWords.swift
//  OpenWidget
//
//  The sentences about a walk that both Home Screen widgets say: how much is
//  left, when it arrives, and that it is over. Written once, so the Trail
//  widget's bottom line and the Trail Stats widget's heading are one wording
//  in every language, and one entry each in the catalog.
//

import Foundation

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

    /// The time of day alone, for a place with room for no words.
    static func clockTime(_ date: Date, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }
}
