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
            coordinate.map { WeatherFocus.distance(from: readAt, to: $0) <= WeatherFocus.trailFollowRadius }
                ?? false
        case .place:
            false
        }
    }
}
