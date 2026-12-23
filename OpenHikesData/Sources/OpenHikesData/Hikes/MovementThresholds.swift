//
//  MovementThresholds.swift
//  OpenHikesData
//
//  What "standing still" and "faster than a person moves on foot" mean, for a
//  saved route's moving time and fastest speed here and for the live
//  recording's in the app. Neither side declares figures of its own, or a hiker
//  would be shown two numbers with one name.
//

import CoreLocation
import Foundation

nonisolated public enum MovementThresholds {
    /// How long a hiker has to stay within ``stationaryNetDisplacement`` before
    /// that stops counting as walking.
    public static let stationaryInterval: TimeInterval = 30
    public static let stationaryNetDisplacement: CLLocationDistance = 15
    /// A fix implying more is rejected live, and no speed is measured across a
    /// saved leg implying more.
    public static let maximumOnFootSpeed: CLLocationSpeed = 8
    /// The window a saved route's fastest speed is measured over.
    /// ``SustainedSpeedAccumulator`` has the measurements it was chosen by.
    public static let sustainedSpeedInterval: TimeInterval = 30
}
