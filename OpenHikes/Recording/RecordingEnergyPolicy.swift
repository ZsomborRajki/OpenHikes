//
//  RecordingEnergyPolicy.swift
//  OpenHikes
//
//  What a recording asks of the GPS, and when it asks for less. The location
//  configuration is a hike recorder's battery budget, so it follows
//  conditions:
//
//  - `desiredAccuracy` drops only for the user and the system, Low Power Mode
//    and thermal pressure. Never for standing still: the first fix after
//    setting off again anchors the next leg, and would be a coarse one.
//  - `distanceFilter` rises for those and for standing still. It is applied
//    inside `locationd`, so it stops fixes before they cost this process
//    anything, and a step past it still arrives at full accuracy.

import CoreLocation
import Foundation

/// One `CLLocationManager` configuration, and what the recording screen says
/// about it.
nonisolated struct RecordingEnergyProfile: Equatable, Sendable {
    let desiredAccuracy: CLLocationAccuracy
    let distanceFilter: CLLocationDistance
    /// Why this profile and not the precise one, phrased for the recording
    /// screen. `nil` when there is nothing to tell the hiker.
    let reason: String?

    /// The default: what a hike is recorded at when nothing is asking for less.
    static let precise = Self(
        desiredAccuracy: kCLLocationAccuracyBest,
        distanceFilter: RecordingEnergyPolicy.walkingDistanceFilter,
        reason: nil
    )

    /// What a paused recording watches with, when it is watching at all.
    ///
    /// No fix taken under it reaches the journal. It only has to notice a
    /// hiker half a kilometre from where they stopped
    /// (``MovementReminderPolicy``), so it is the cheapest configuration that
    /// can. With Always authorization significant location changes watch
    /// instead, which cost nothing.
    ///
    /// It gives no reason: only the hiker ends this pause, and a line about
    /// watching for them to set off reads as Auto-Pause's promise to resume.
    static let pausedWatch = Self(
        desiredAccuracy: RecordingEnergyPolicy.pausedWatchAccuracy,
        distanceFilter: RecordingEnergyPolicy.pausedWatchDistanceFilter,
        reason: nil
    )
}

nonisolated enum RecordingEnergyPolicy {
    /// Fine enough that the line follows a switchback, coarse enough that GPS
    /// jitter alone rarely clears it.
    static let walkingDistanceFilter: CLLocationDistance = 10
    /// Applied once ``RecordingDistanceAccumulator`` reports a stop. Above the
    /// horizontal accuracy a good fix reports, so noise around a stationary
    /// position no longer wakes the app and a departure still does.
    static let stationaryDistanceFilter: CLLocationDistance = 25
    /// Still well inside ``RecordingFixPolicy/maximumHorizontalAccuracy``, or
    /// a conserving recording would quietly record nothing.
    static let conservingAccuracy = kCLLocationAccuracyNearestTenMeters
    /// Pairs with ten-metre accuracy: no point waking for every ten metres of
    /// it.
    static let conservingDistanceFilter: CLLocationDistance = 20
    /// What ``RecordingEnergyProfile/pausedWatch`` asks for. Coarse on both
    /// axes, because the question is a five-hundred-metre one: about one
    /// wakeup per two minutes of walking instead of one per ten seconds.
    static let pausedWatchAccuracy = kCLLocationAccuracyHundredMeters
    static let pausedWatchDistanceFilter: CLLocationDistance = 100

    /// Everything the policy is allowed to look at.
    struct Conditions: Equatable, Sendable {
        /// The user has asked the whole system to do less.
        var isLowPowerModeEnabled = false
        /// The device is already throttling, and the most expensive
        /// positioning mode makes that worse.
        var thermalState: ProcessInfo.ThermalState = .nominal
        /// ``RecordingDistanceAccumulator/isStationary``.
        var isStationary = false
        /// The app has paused the recording at a stop and is watching for the
        /// walk away. The feed is kept as a standing-still recording has it,
        /// because the first fixes of that walk are the next segment's.
        var isAutoPaused = false
    }

    /// `.fair` is not included: a phone in a jacket pocket in direct sun sits
    /// there for an entire summer walk, which would make the conserving
    /// profile the normal one.
    static func conserves(_ thermalState: ProcessInfo.ThermalState) -> Bool {
        thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    static func profile(for conditions: Conditions) -> RecordingEnergyProfile {
        let lowPower = conditions.isLowPowerModeEnabled
        let hot = conserves(conditions.thermalState)
        let conserving = lowPower || hot

        let accuracy = conserving ? conservingAccuracy : kCLLocationAccuracyBest
        // The larger filter wins: both conditions are reasons to be woken less
        // often.
        let standsStill = conditions.isStationary || conditions.isAutoPaused
        let filter = max(
            conserving ? conservingDistanceFilter : walkingDistanceFilter,
            standsStill ? stationaryDistanceFilter : 0
        )

        return RecordingEnergyProfile(
            desiredAccuracy: accuracy,
            distanceFilter: filter,
            // An auto-pause says so before anything else, because only this
            // line tells the hiker that the app made the pause.
            reason: conditions.isAutoPaused
                ? String(localized: "Auto-paused — recording resumes when you walk on.")
                : reason(lowPower: lowPower, hot: hot, stationary: conditions.isStationary)
        )
    }

    /// Says both what happened and what the app does about it: this is all the
    /// recording screen shows of a degraded profile.
    private static func reason(
        lowPower: Bool,
        hot: Bool,
        stationary: Bool
    ) -> String? {
        if lowPower, hot { return String(
            localized: "Low Power Mode and heat — recording at ten-meter accuracy to save battery."
        ) }
        if lowPower { return String(localized: "Low Power Mode — recording at ten-meter accuracy to save battery.") }
        if hot { return String(localized: "The device is warm — recording at ten-meter accuracy until it cools.") }
        if stationary { return String(localized: "You’ve stopped — checking position less often until you move on.") }
        return nil
    }
}
