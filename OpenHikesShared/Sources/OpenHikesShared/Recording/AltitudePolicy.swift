//
//  AltitudePolicy.swift
//  OpenHikesShared
//
//  Which GPS heights a recording is allowed to believe, on the phone, on the
//  watch and in the widget's sparse anchors alike.
//
//  Refused as a fix comes in, because `ElevationAccumulator`'s deadband cannot
//  clean a swing of a hundred metres, and because a journal, which
//  `WatchWalkAccumulator` replays, keeps a height without its accuracy. Each
//  caller keeps the position and drops only the altitude: the accumulator
//  skips a missing height, so the climb across the stretch still counts.

import Foundation

/// When a GPS altitude can be kept on a recorded fix.
public enum AltitudePolicy {
    /// Above this many metres of vertical uncertainty a height is a guess. Raw
    /// GPS height wanders by ±5–15 m even under a clear sky; past that, the
    /// swings are as large as the hills.
    public static let maximumVerticalAccuracy: Double = 15

    /// `altitude`, or `nil` when it should not be recorded.
    ///
    /// A negative `verticalAccuracy` is Core Location saying the altitude is
    /// invalid; zero is a valid claim. A non-finite altitude is refused
    /// whatever its accuracy, because it would turn every statistic derived
    /// from it into NaN, and `JSONEncoder` cannot write it.
    public static func trustedAltitude(_ altitude: Double, verticalAccuracy: Double) -> Double? {
        guard verticalAccuracy >= 0,
              verticalAccuracy <= maximumVerticalAccuracy,
              altitude.isFinite
        else { return nil }
        return altitude
    }
}
