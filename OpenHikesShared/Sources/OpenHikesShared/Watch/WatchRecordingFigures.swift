//
//  WatchRecordingFigures.swift
//  OpenHikesShared
//
//  The four figures under the clock on the watch's recording screen. A caption
//  and its number are decided together here, so that a speed is never drawn as
//  a pace.
//
//  A heart rate has an age. HealthKit calls back only when it collects a
//  sample, and its latest quantity never goes back to none, so with the watch
//  off the wrist the last number would stay up and read as live. So a reading
//  carries the time it was sampled, and past ``heartRateFreshness`` it is no
//  reading. ``heartRateRedraws(sampledAt:)`` names the moments the screen has
//  to be drawn again, since a stale one brings no callback.
//

import Foundation

public struct WatchRecordingFigures: Equatable, Sendable {
    /// The caption is drawn under the value and names it to VoiceOver.
    public struct Figure: Equatable, Sendable {
        public let caption: Caption
        public let value: String
        /// ``value`` as VoiceOver is given it, with its unit in words.
        public let spokenValue: String

        /// - Parameter spokenValue: left out for a figure with no unit to say.
        init(caption: Caption, value: String, spokenValue: String? = nil) {
            self.caption = caption
            self.value = value
            self.spokenValue = spokenValue ?? value
        }
    }

    /// Which caption a figure takes. The words are in
    /// `WatchRecordingFigures+Caption.swift`, because only an app target's
    /// build extracts strings into its String Catalog.
    public enum Caption: Equatable, Sendable {
        case distance
        case climb
        case averageSpeed
        case heartRate
    }

    public let distance: Figure
    public let climb: Figure
    public let averageSpeed: Figure

    public init(
        distanceMeters: Double,
        elevationGainMeters: Double?,
        averageSpeedMetersPerSecond: Double?,
        locale: Locale = .current
    ) {
        distance = Figure(
            caption: .distance,
            value: WidgetFormat.length(meters: distanceMeters, locale: locale),
            spokenValue: WidgetFormat.length(meters: distanceMeters, locale: locale, width: .wide)
        )
        climb = Figure(
            caption: .climb,
            value: Self.climbText(elevationGainMeters, locale: locale),
            spokenValue: Self.climbText(elevationGainMeters, locale: locale, width: .wide)
        )
        averageSpeed = Figure(
            caption: .averageSpeed,
            value: Self.speedText(averageSpeedMetersPerSecond, locale: locale),
            spokenValue: Self.speedText(averageSpeedMetersPerSecond, locale: locale, width: .wide)
        )
    }

    /// A dash until ``WatchWalkAccumulator/reportedElevationGainMeters`` has an
    /// answer. A measured level walk reads 0 m.
    private static func climbText(
        _ meters: Double?,
        locale: Locale,
        width: Measurement<UnitLength>.FormatStyle.UnitWidth = .abbreviated
    ) -> String {
        guard let meters else { return WidgetFormat.missing }
        return WidgetFormat.elevation(meters: meters, locale: locale, width: width)
    }

    private static func speedText(
        _ metersPerSecond: Double?,
        locale: Locale,
        width: Measurement<UnitSpeed>.FormatStyle.UnitWidth = .abbreviated
    ) -> String {
        guard let metersPerSecond else { return WidgetFormat.missing }
        return WidgetFormat.speed(metersPerSecond: metersPerSecond, locale: locale, width: width)
    }

    /// How long a sample is still the hiker's heart rate. A workout session
    /// samples every few seconds, but less often in Low Power Mode, which
    /// should not flicker a dash between readings.
    public static let heartRateFreshness: TimeInterval = 120

    /// When the heart figure has to be drawn, for an explicit timeline: at the
    /// sample, and as it goes stale.
    ///
    /// It ends on a date that never comes, because an explicit timeline was
    /// measured never to draw its last date, where the documentation says it
    /// does. With the expiry last, a stale reading would stay up.
    public static func heartRateRedraws(sampledAt: Date?) -> [Date] {
        guard let sampledAt else { return [] }
        return [sampledAt, sampledAt.addingTimeInterval(heartRateFreshness), .distantFuture]
    }

    public static func heartRate(bpm: Double?, sampledAt: Date?, now: Date) -> Figure {
        Figure(caption: .heartRate, value: heartRateText(bpm, sampledAt: sampledAt, now: now))
    }

    /// A dash while there is no reading, since 0 bpm would alarm: before the
    /// first sample, which never comes without permission to read it, without a
    /// sample time, and past ``heartRateFreshness``. A value that is not finite
    /// is none either, and `Int(_:)` would trap on it.
    private static func heartRateText(_ beats: Double?, sampledAt: Date?, now: Date) -> String {
        guard let beats, beats.isFinite, let sampledAt,
              now.timeIntervalSince(sampledAt) < heartRateFreshness
        else { return WidgetFormat.missing }
        return "\(Int(beats.rounded()))"
    }
}
