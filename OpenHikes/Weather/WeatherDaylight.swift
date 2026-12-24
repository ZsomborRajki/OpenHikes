//
//  WeatherDaylight.swift
//  OpenHikes
//
//  One day's light.
//
//  **Every time is optional, because there are places with no sunrise and no
//  sunset, and people hike in them.** North of the Arctic Circle WeatherKit
//  sends none in June. That is a fact to draw, not a failure.
//
//  **Civil dusk as well as sunset**, because it is dusk that ends a walk:
//  there is light to walk by until then, in the mountains 25 to 40 minutes
//  after the sun has gone.
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated struct WeatherDaylight: Codable, Equatable, Sendable {
    var sunrise: Date?
    var sunset: Date?
    /// When there stops being enough light to walk by.
    var civilDusk: Date?

    /// Whether there is anything to draw.
    var hasDaylightTimes: Bool {
        sunrise != nil || sunset != nil || civilDusk != nil
    }

    /// How long until civil dusk. `nil` without one, and once it has passed.
    func remainingLight(asOf date: Date) -> TimeInterval? {
        guard let civilDusk else { return nil }
        let remaining = civilDusk.timeIntervalSince(date)
        return remaining > 0 ? remaining : nil
    }
}

extension WeatherDaylight {
    /// The light `week` has for a walk at `now`: that of the day in progress,
    /// or of the day before while its dusk is still to come, because in a
    /// northern summer civil dusk can come after midnight.
    ///
    /// Not simply the first day's: in an old reading that dusk has passed, and
    /// ``DuskWatch`` says nothing of one that has. `nil` when no day is in
    /// progress.
    nonisolated static func forWalk(in week: [WeatherDaySummary], asOf now: Date) -> Self? {
        guard let today = WeatherForecastDay.index(
            containing: now,
            startingAt: week.map(\.date),
            calendar: .autoupdatingCurrent
        ) else { return nil }
        let lastEvening = week[..<today].last?.daylight
        return lastEvening?.remainingLight(asOf: now) == nil ? week[today].daylight : lastEvening
    }
}

extension WeatherSubject {
    /// Whether a reading requested for this subject is about the walk on
    /// `hikeID`, and so may tell it when its light goes (``DuskWatch``).
    ///
    /// It is when it is the walked trail's own, or taken within
    /// ``WeatherFocus/trailFollowRadius`` of `coordinate`, where the walk is.
    /// A searched place never is, however near: the hiker asked about that
    /// place, not about here.
    ///
    /// Ask it of the subject a reading was requested for, never of the
    /// badge's, which moves on ahead of the next reading
    /// (``WeatherManager/daylight(forWalkOn:at:asOf:)``).
    nonisolated func isAbout(walkOn hikeID: UUID, at coordinate: CLLocationCoordinate2D?) -> Bool {
        switch self {
        case .trail(_, hikeID, _):
            true
        case .me(let readAt), .trail(let readAt, _, _):
            coordinate.map { RouteGeometry.distanceMeters(from: readAt, to: $0) <= WeatherFocus.trailFollowRadius }
                ?? false
        case .place:
            false
        }
    }
}
