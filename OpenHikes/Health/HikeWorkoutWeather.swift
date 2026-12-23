//
//  HikeWorkoutWeather.swift
//  OpenHikes
//
//  The weather a finished walk is written to Health with.
//
//  Health draws it as a fact about the workout and cannot say how old it is,
//  and the badge always holds some reading. So one is attached only when it is
//  about the hiker, not a searched city or a selected trail, and was taken
//  during the walk, give or take ``WeatherPollingPolicy/stalenessInterval``.
//
//  `HKMetadataKeyWeatherCondition` is left out, because ``WeatherSnapshot``
//  keeps only the condition's localized words and symbol, and either would be a
//  guess at it.
//

import Foundation

nonisolated struct HikeWorkoutWeather: Equatable, Sendable {
    let temperature: Measurement<UnitTemperature>
    /// Relative humidity, 0...1, as HealthKit's percent unit expects.
    let humidity: Double

    /// `nil` when `state` holds no reading about this walk: see this file's
    /// header.
    ///
    /// - Parameter endedAt: when the walk stopped by the clock, pauses
    ///   included. The badge goes on being refreshed through a pause.
    init?(
        state: WeatherBadgeState,
        walkFrom startedAt: Date,
        to endedAt: Date,
        policy: WeatherPollingPolicy = .standard
    ) {
        guard case .reading(let snapshot, subject: .me) = state else { return nil }
        let window = policy.stalenessInterval
        let capturedAt = snapshot.capturedAt
        guard capturedAt >= startedAt.addingTimeInterval(-window),
              capturedAt <= endedAt.addingTimeInterval(window) else { return nil }
        let relative = snapshot.conditions.humidity
        guard snapshot.temperature.value.isFinite,
              relative.isFinite, (0...1).contains(relative) else { return nil }
        temperature = snapshot.temperature
        humidity = relative
    }
}
