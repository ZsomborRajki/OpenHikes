//
//  WalkShareFigures.swift
//  OpenHikes
//
//  The numbers a walk's share card can print, worked out once when the card
//  is opened rather than on every pass of the editor.
//
//  Every figure is the walk's own, never the trail's: the distance is what the
//  walk covered, the climb is what the covered stretches climb the way they
//  were walked, and the speed is the length walked, both ways counted, over
//  the active clock — so a walk abandoned halfway does not advertise the whole
//  trail's ascent, a walk down from the trail's stored end does not advertise
//  its climb, and neither a pause nor turning back drags the speed down. The
//  summary screen beside it shows the trail's figures for context; a card sent
//  to somebody else has no such context to lean on.
//

import Foundation
import OpenHikesData
import OpenHikesShared

/// One figure the stats box can carry.
///
/// The raw values are kept in the saved layout (`SettingsKey.walkShareLayout`),
/// so they are a storage contract: a renamed case drops a hiker's choice.
nonisolated enum WalkShareStat: String, Codable, Sendable {
    case ascent = "ascent"
    case completion = "completion"
    case descent = "descent"
    case distance = "distance"
    case speed = "speed"
    case time = "time"

    /// The order the menu offers them in and the box prints them in, which
    /// is how much a hiker is likely to want each rather than the alphabet.
    ///
    /// The walk's date is not one of them: it is printed under the trail's
    /// name, where a date belongs, and costs none of the four places — see
    /// ``WalkShareLayout/showsDate``.
    static let menuOrder: [Self] = [.distance, .ascent, .time, .speed, .descent, .completion]

    /// How many the box holds. Past four it stops being a glance and the
    /// photograph starts losing to the numbers.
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

    /// What the figure is called in full: what the *Figures* menu lists and
    /// what VoiceOver reads the box by. The card's caption, ``label``, is the
    /// same words except where the box has no room for them.
    ///
    /// The menu spells it out rather than speaking a name it does not show,
    /// because its items are controls, and what a hiker reads on one is what
    /// they would say to Voice Control to pick it.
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

/// The walk's figures, as values the share card's renderer can carry off the
/// main actor.
nonisolated struct WalkShareFigures: Equatable, Sendable {
    /// The trail's name, which the card prints over the figures.
    let title: String
    /// The ground the walk covered, a stretch walked there and back counted
    /// once: what *Distance* prints.
    let coveredMeters: Double
    /// The length walked, both ways counted: what the speed divides.
    let walkedMeters: Double
    let activeSeconds: Double
    /// The covered stretches' climb, each the way it was walked — see
    /// ``RouteProfile/climb(walking:)`` — or `nil` when it cannot be said: no
    /// heights on the route, or a route changed since the walk.
    let ascentMeters: Double?
    let descentMeters: Double?
    /// Covered over the trail's length at the time, 0…1.
    let completion: Double
    let startedAt: Date

    /// The length walked over the active clock, or `nil` for a walk too short
    /// to have a speed.
    var averageMetersPerSecond: Double? {
        guard activeSeconds > 0, walkedMeters > 0 else { return nil }
        return walkedMeters / activeSeconds
    }

    /// The text for `stat`, or `nil` when there is nothing true to print —
    /// which is what takes the row off the card rather than printing a dash
    /// on a picture somebody else will look at.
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

    /// The day the walk began, as the card prints it under the trail's name.
    func dateText(locale: Locale = .autoupdatingCurrent) -> String {
        startedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
    }

    /// What VoiceOver reads the stats box as: the date when the box prints
    /// it, then each of `shown` the box prints, by its
    /// ``WalkShareStat/name``, and none it leaves off.
    func spokenSummary(
        of shown: [WalkShareStat],
        showsDate: Bool = false,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let lead = showsDate ? [dateText(locale: locale)] : []
        return (lead + shown.compactMap { stat in value(of: stat, locale: locale).map { "\(stat.name) \($0)" } })
            .joined(separator: ", ")
    }
}

extension WalkShareFigures {
    /// The figures of `walk`, with its climb read along `profile` when the
    /// route is still the one it was walked along.
    ///
    /// - Parameter profile: `nil` when the trail has changed since the walk —
    ///   the stretches are metres along *that* route, so measuring their
    ///   climb on another would be measuring somewhere else.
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
