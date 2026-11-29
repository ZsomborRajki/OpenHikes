//
//  TrailStopLine.swift
//  OpenHikes
//
//  What a stop says in words: its heading, and the line under it.
//
//  One place, because three things say it — the stop's row, its pin and its
//  card — and a hiker reading two of them at once must be told one thing.
//
//  ## The number is the dot's, so the row's words do not repeat it
//
//  Every pin carries its place in the route, and its row leads with the same
//  numbered dot. So the row has no need to say "Stop 3" under a name, and what
//  the second line has room for instead is what differs from one stop to the
//  next however alike their names are: how high it stands and how far along it
//  is. An end keeps its word there, because *Start* and *Destination* are
//  facts about the route that a number does not state.
//
//  The pin's subtitle and the row's spoken value do say the role, always:
//  VoiceOver does not read the digit inside a dot, and the card draws no dot
//  at all.
//
//  ## A heading for a spot nothing names
//
//  A stop on a hillside often has no name to be found — see
//  ``TrailStopNamer`` for the four places one is looked for. What it always
//  has, once the elevation squares answer, is a height, and "Point at 1,420 m"
//  tells it from the stop before it where "Stop 3" beside "Stop 2" did not.
//  Only a stop between the ends reads that way: an unnamed start is *Start*,
//  which says more than its height does, and carries the height underneath.
//

import Foundation
import OpenHikesData

nonisolated enum TrailStopLine {
    /// The heading: the stop's name, a height for a stop along the way that
    /// nothing has named, and the role's own word otherwise.
    static func heading(of waypoint: TrailWaypoint, as role: TrailStopRole) -> String {
        if !waypoint.name.isEmpty { return waypoint.name }
        if let height = headingHeight(of: waypoint, as: role) {
            return String(localized: "Point at \(elevation(height))")
        }
        return role.title
    }

    /// The line under the heading, or `nil` when there is nothing to add to
    /// it — an unnamed start whose height is not known.
    ///
    /// - Parameter saysStopNumber: whether a stop along the way is called by
    ///   its number here. False for a row, which leads with the numbered dot;
    ///   true for the card, which draws none.
    static func detail(
        of waypoint: TrailWaypoint,
        as role: TrailStopRole,
        along meters: Double,
        saysStopNumber: Bool = false
    ) -> String? {
        let parts = [
            hiddenRole(of: waypoint, as: role, includingStops: saysStopNumber),
            detailHeight(of: waypoint, as: role).map(elevation),
            meters > 0 ? length(meters) : nil,
        ].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The same line for VoiceOver, on a pin and on a row: the role whenever
    /// the heading is not it, and the height with its unit said in full,
    /// because "m" is read out as a letter otherwise. Empty when there is
    /// nothing to add.
    static func spokenDetail(
        of waypoint: TrailWaypoint,
        as role: TrailStopRole,
        along meters: Double
    ) -> String {
        [
            hiddenRole(of: waypoint, as: role, includingStops: true),
            detailHeight(of: waypoint, as: role).map { height in
                HikeFormat.spokenElevation(Measurement(value: height, unit: UnitLength.meters))
            },
            meters > 0 ? length(meters) : nil,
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
        HikeFormat.elevation(Measurement(value: meters, unit: UnitLength.meters))
    }

    private static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
}
