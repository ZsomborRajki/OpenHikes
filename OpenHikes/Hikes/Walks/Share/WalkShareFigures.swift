//
//  WalkShareFigures.swift
//  OpenHikes
//
//  The numbers a walk's share card can print, worked out once when the card
//  is opened. Every figure is the walk's own, never the trail's: a card sent
//  to somebody else has nothing beside it to say otherwise.
//

import Foundation
import OpenHikesData
import OpenHikesShared

/// One figure the stats box can carry. The raw values are kept in the saved
/// layout (`SettingsKey.walkShareLayout`): a renamed case drops a hiker's
/// choice.
nonisolated enum WalkShareStat: String, Codable, Sendable {
    case ascent = "ascent"
    case completion = "completion"
    case descent = "descent"
    case distance = "distance"
    case speed = "speed"
    case time = "time"

    /// The order the menu offers them in and the box prints them in.
    static let menuOrder: [Self] = [.distance, .ascent, .time, .speed, .descent, .completion]

    /// Past four the photograph starts losing to the numbers.
    static let maximumShown = 4
    static let defaultShown: [Self] = [.distance, .ascent, .time, .speed]

    var label: String {
        switch self {
        case .distance: String(localized: "Distance")
        case .ascent: String(localized: "Ascent")
        case .time: String(localized: "Time")
        case .speed: String(localized: "Avg Speed")
        case .descent: String(localized: "Descent")
        case .completion: String(localized: "Completed")
        }
    }

    /// What the figure is called in full, in the *Figures* menu and to
    /// VoiceOver. The menu shows it, because what a hiker reads on a control is
    /// what they say to Voice Control to pick it.
    var name: String {
        switch self {
        case .speed: String(localized: "Average Speed")
        case .ascent, .completion, .descent, .distance, .time: label
        }
    }

    var symbol: String {
        switch self {
        case .distance: "point.topleft.down.to.point.bottomright.curvepath"
        case .ascent: "arrow.up.right"
        case .time: "clock"
        case .speed: "speedometer"
        case .descent: "arrow.down.right"
        case .completion: "flag.checkered"
        }
    }
}

nonisolated struct WalkShareFigures: Equatable, Sendable {
    let title: String
    /// The ground the walk covered, a stretch walked there and back counted
    /// once.
    let coveredMeters: Double
    /// The length walked, both ways counted: what the speed divides.
    let walkedMeters: Double
    let activeSeconds: Double
    /// The covered stretches' climb, each the way it was walked. `nil` with no
    /// heights on the route, or a route changed since the walk.
    let ascentMeters: Double?
    let descentMeters: Double?
    /// Covered over the trail's length at the time, 0…1.
    let completion: Double
    let startedAt: Date

    /// `nil` for a walk too short to have a speed.
    var averageMetersPerSecond: Double? {
        guard activeSeconds > 0, walkedMeters > 0 else { return nil }
        return walkedMeters / activeSeconds
    }

    /// The text for `stat`, or `nil` when there is nothing true to print, which
    /// takes the row off the card.
    func value(of stat: WalkShareStat, locale: Locale = .autoupdatingCurrent) -> String? {
        switch stat {
        case .distance:
            return WidgetFormat.length(meters: coveredMeters, locale: locale)
        case .ascent:
            return ascentMeters.map { WidgetFormat.elevation(meters: $0, locale: locale) }
        case .descent:
            return descentMeters.map { WidgetFormat.elevation(meters: $0, locale: locale) }
        case .time:
            return activeSeconds > 0 ? HikeFormat.duration(activeSeconds) : nil
        case .speed:
            return averageMetersPerSecond.map { WidgetFormat.speed(metersPerSecond: $0, locale: locale) }
        case .completion:
            return WidgetFormat.percent(completion, locale: locale)
        }
    }

    /// ``value(of:locale:)`` as VoiceOver is given it, with its unit in words.
    func spokenValue(of stat: WalkShareStat, locale: Locale = .autoupdatingCurrent) -> String? {
        switch stat {
        case .distance:
            return HikeFormat.spokenLength(coveredMeters, locale: locale)
        case .ascent:
            return ascentMeters.map { HikeFormat.spokenElevation($0, locale: locale) }
        case .descent:
            return descentMeters.map { HikeFormat.spokenElevation($0, locale: locale) }
        case .time:
            return activeSeconds > 0 ? HikeFormat.spokenDuration(activeSeconds) : nil
        case .speed:
            return averageMetersPerSecond.map { HikeFormat.spokenSpeed($0, locale: locale) }
        case .completion:
            return value(of: stat, locale: locale)
        }
    }

    func dateText(locale: Locale = .autoupdatingCurrent) -> String {
        startedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
    }

    /// What VoiceOver reads the stats box as: what the box prints, and nothing
    /// it leaves off.
    func spokenSummary(
        of shown: [WalkShareStat],
        showsDate: Bool = false,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        // An imported file can leave a hike without a name.
        let name = title.isEmpty ? [] : [title]
        let day = showsDate ? [dateText(locale: locale)] : []
        let printed = shown.compactMap { stat in spokenValue(of: stat, locale: locale).map { "\(stat.name) \($0)" } }
        return (name + day + printed).joined(separator: ", ")
    }
}

extension WalkShareFigures {
    /// - Parameter profile: `nil` when the trail has changed since the walk:
    ///   the stretches are meters along the line that was walked.
    init(walk: HikeWalk, title: String, profile: RouteProfile?) {
        let coverage = walk.coverage
        let climb = profile.flatMap { $0.climb(walking: coverage) }
        self.init(
            title: title,
            coveredMeters: coverage.coveredMeters,
            walkedMeters: coverage.walkedMeters,
            activeSeconds: walk.activeSeconds,
            ascentMeters: climb?.gainMeters,
            descentMeters: climb?.lossMeters,
            completion: walk.coveredFraction,
            startedAt: walk.startedAt
        )
    }
}
