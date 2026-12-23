//
//  WeatherAlerts.swift
//  OpenHikes
//
//  Severe-weather alerts.
//
//  **Nobody watching is not the same as nothing to report.** WeatherKit
//  answers `nil`, and not an empty list, where it has no alerting partner.
//  Drawn alike, the two would tell a hiker the ridge is clear in a country
//  nobody reports from, so ``WeatherAlerts`` has a case for each.
//
//  **The link is an obligation.** WeatherKit's terms ask that an alert be
//  shown with a link to the issuing authority's page, so
//  ``WeatherAlertSummary/detailsURL`` is not optional.
//

import Foundation
import WeatherKit

/// How bad the issuing authority says it is.
///
/// Our own spelling of WeatherKit's enum, because it is stored with the
/// reading. `unknown` is an alert nobody graded, and sorts lowest: that is no
/// evidence of danger.
nonisolated enum WeatherAlertSeverity: String, Codable, Comparable, Sendable {
    // Alphabetical for the linter. The order that matters is ``rank``.
    case extreme = "extreme"
    case minor = "minor"
    case moderate = "moderate"
    case severe = "severe"
    case unknown = "unknown"

    private var rank: Int {
        switch self {
        case .unknown: 0
        case .minor: 1
        case .moderate: 2
        case .severe: 3
        case .extreme: 4
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }

    var symbolName: String {
        switch self {
        case .extreme, .severe: "exclamationmark.triangle.fill"
        case .moderate: "exclamationmark.circle.fill"
        case .minor, .unknown: "info.circle.fill"
        }
    }
}

/// One alert.
nonisolated struct WeatherAlertSummary: Codable, Equatable, Identifiable, Sendable {
    /// What ``WeatherAlertWatch`` remembers an alert by. WeatherKit gives it
    /// no identifier, so it is made of the headline and the page's address,
    /// which stay the same for as long as the alert stands.
    var id: String
    var summary: String
    var severity: WeatherAlertSeverity
    /// The issuing authority's own page.
    var detailsURL: URL
    var source: String
    // No end time, because WeatherKit carries none: an alert's
    // `metadata.expirationDate` says when the response stops being current,
    // not when the warning is lifted.
}

nonisolated extension WeatherAlertSummary {
    /// Worst first. Alerts of one grade keep the order they were sent in,
    /// because `sorted(by:)` is stable.
    static func worstFirst(_ summaries: [Self]) -> [Self] {
        summaries.sorted { $0.severity > $1.severity }
    }
}

/// What `.alerts` said about a place. An array could not tell the two empties
/// apart.
nonisolated enum WeatherAlerts: Codable, Equatable, Sendable {
    /// At least one alert stands. Never empty (``init(_:)``).
    case active([WeatherAlertSummary])
    /// Somebody is watching this place and has nothing to report.
    case clear
    /// Nobody is watching this place. Not a failure, and not good news.
    case unavailable

    var summaries: [WeatherAlertSummary] {
        guard case .active(let summaries) = self else { return [] }
        return summaries
    }
}

extension WeatherAlerts {
    /// - Parameter alerts: exactly what WeatherKit returned. The linter would
    ///   have an empty array for the `nil`, which is the difference this type
    ///   is for.
    nonisolated init(_ alerts: [WeatherAlert]?) { // swiftlint:disable:this discouraged_optional_collection
        guard let alerts else {
            self = .unavailable
            return
        }
        let summaries = alerts.map(WeatherAlertSummary.init)
        self = summaries.isEmpty ? .clear : .active(summaries)
    }
}

extension WeatherAlertSummary {
    nonisolated init(_ alert: WeatherAlert) {
        self.init(
            id: alert.summary + alert.detailsURL.absoluteString,
            summary: alert.summary,
            severity: WeatherAlertSeverity(alert.severity),
            detailsURL: alert.detailsURL,
            source: alert.source
        )
    }
}

extension WeatherAlertSeverity {
    /// A grade this build does not know reads as ``unknown``, which interrupts
    /// nobody.
    nonisolated init(_ severity: WeatherSeverity) {
        switch severity {
        case .extreme: self = .extreme
        case .severe: self = .severe
        case .moderate: self = .moderate
        case .minor: self = .minor
        case .unknown: self = .unknown
        @unknown default: self = .unknown
        }
    }
}
