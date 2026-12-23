//
//  WeatherSunPath.swift
//  OpenHikes
//
//  The sun's day as a curve, for the daylight card: one turn of a cosine, a
//  day wide, with the horizon drawn at the height it has at sunrise and at
//  sunset. So a short day leaves little of it above the line, with no figures
//  but those two times.
//
//  Solar noon is taken as the middle of the day's light, which is off by less
//  than the dot is wide.
//

import Foundation

nonisolated struct WeatherSunPath: Equatable, Sendable {
    private static let daySeconds: TimeInterval = 86_400

    let sunrise: Date
    let sunset: Date

    /// `nil` with no sunrise or no sunset, as in a polar summer, or when the
    /// two are out of order or a day apart.
    init?(_ daylight: WeatherDaylight) {
        guard let rises = daylight.sunrise, let sets = daylight.sunset else { return nil }
        self.init(sunrise: rises, sunset: sets)
    }

    init?(sunrise: Date, sunset: Date) {
        let length = sunset.timeIntervalSince(sunrise)
        guard length > 0, length < Self.daySeconds else { return nil }
        self.sunrise = sunrise
        self.sunset = sunset
    }

    var noon: Date {
        sunrise.addingTimeInterval(sunset.timeIntervalSince(sunrise) / 2)
    }

    /// Where on the curve a moment is, in radians: 0 at noon, −π and π at the
    /// midnights either side, which hold any moment beyond them.
    func phase(at date: Date) -> Double {
        let turn = date.timeIntervalSince(noon) / Self.daySeconds * 2 * .pi
        return min(max(turn, -.pi), .pi)
    }

    /// How high the sun stands at a moment, 1 at noon and −1 at midnight.
    func height(at date: Date) -> Double {
        cos(phase(at: date))
    }

    var horizon: Double {
        height(at: sunrise)
    }

    func isUp(at date: Date) -> Bool {
        sunrise <= date && date < sunset
    }
}
