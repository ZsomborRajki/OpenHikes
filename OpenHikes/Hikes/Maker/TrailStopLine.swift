//
//  TrailStopLine.swift
//  OpenHikes
//
//  What a stop says in words: its heading, and the line under it. One place,
//  because its row, its pin and its card must say one thing.
//
//  **The row does not repeat its number**, which its dot carries. The second
//  line has the height and the distance instead, which tell stops with like
//  names apart. An end keeps its word, because a number does not say *Start*
//  or *Destination*. The pin's subtitle and the row's spoken value always say
//  the role: VoiceOver does not read the digit in a dot, and the card draws
//  no dot.
//
//  **A stop nothing names is headed by its height**: "Point at 1,420 m" tells
//  it from the stop before, where "Stop 3" beside "Stop 2" does not. Only
//  between the ends: *Start* says more than its height does.
//

import Foundation
import OpenHikesData

nonisolated enum TrailStopLine {
    /// The heading: the stop's name, a height for a stop along the way that
    /// nothing has named, and the role's own word otherwise.
    static func heading(of waypoint: TrailWaypoint, as role: TrailStopRole) -> String {
        heading(of: waypoint, as: role) { HikeFormat.elevation($0) }
    }

    /// The same heading for VoiceOver.
    static func spokenHeading(
        of waypoint: TrailWaypoint,
        as role: TrailStopRole,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        heading(of: waypoint, as: role) { HikeFormat.spokenElevation($0, locale: locale) }
    }

    private static func heading(
        of waypoint: TrailWaypoint,
        as role: TrailStopRole,
        height written: (Double) -> String
    ) -> String {
        if !waypoint.name.isEmpty { return waypoint.name }
        if let height = headingHeight(of: waypoint, as: role) {
            return String(localized: "Point at \(written(height))")
        }
        return role.title
    }

    /// The line under the heading, or `nil` when there is nothing to add to it.
    ///
    /// - Parameter saysStopNumber: whether a stop along the way is called by
    ///   its number here. True for the card, which draws no numbered dot.
    static func detail(
        of waypoint: TrailWaypoint,
        as role: TrailStopRole,
        along meters: Double,
        saysStopNumber: Bool = false
    ) -> String? {
        let parts = [
            hiddenRole(of: waypoint, as: role, includingStops: saysStopNumber),
            detailHeight(of: waypoint, as: role).map(elevation),
            meters > 0 ? HikeFormat.length(meters) : nil,
        ].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The same line for VoiceOver: the role whenever the heading is not it,
    /// and the figures with their units in words, because "m" and "km" are
    /// otherwise read out as letters. Empty when there is nothing to add.
    static func spokenDetail(
        of waypoint: TrailWaypoint,
        as role: TrailStopRole,
        along meters: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        [
            hiddenRole(of: waypoint, as: role, includingStops: true),
            detailHeight(of: waypoint, as: role).map { HikeFormat.spokenElevation($0, locale: locale) },
            meters > 0 ? HikeFormat.spokenLength(meters, locale: locale) : nil,
        ]
        .compactMap(\.self)
        .joined(separator: ", ")
    }

    /// The height a heading is made of: a stop along the way with no name.
    private static func headingHeight(of waypoint: TrailWaypoint, as role: TrailStopRole) -> Double? {
        guard waypoint.name.isEmpty, case .stop = role else { return nil }
        return waypoint.heightMeters
    }

    /// The height the second line carries: every stop's, except where the
    /// heading has already said it.
    private static func detailHeight(of waypoint: TrailWaypoint, as role: TrailStopRole) -> Double? {
        headingHeight(of: waypoint, as: role) == nil ? waypoint.heightMeters : nil
    }

    /// The role's word, when the heading is something else.
    private static func hiddenRole(
        of waypoint: TrailWaypoint,
        as role: TrailStopRole,
        includingStops: Bool
    ) -> String? {
        guard heading(of: waypoint, as: role) != role.title else { return nil }
        if case .stop = role, !includingStops { return nil }
        return role.title
    }

    private static func elevation(_ meters: Double) -> String {
        HikeFormat.elevation(meters)
    }
}
