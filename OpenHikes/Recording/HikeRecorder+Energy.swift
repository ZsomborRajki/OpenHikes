//
//  HikeRecorder+Energy.swift
//  OpenHikes
//
//  When the recorder asks ``RecordingEnergyPolicy`` how hard to run the GPS:
//  at the start of a session, at every accepted fix, and at every change of
//  the power state, which can land at a summit where no fix is coming. Never
//  on a timer, which would be a wakeup per period to answer "no".

import Foundation
import Observation

extension HikeRecorder {
    /// What the GPS should be configured as, given everything currently known.
    func resolvedEnergyProfile() -> RecordingEnergyProfile {
        let power = powerMonitor.state
        let profile = RecordingEnergyPolicy.profile(
            for: RecordingEnergyPolicy.Conditions(
                isLowPowerModeEnabled: power.isLowPowerModeEnabled,
                thermalState: power.thermalState,
                // Only while fixes are being taken: a paused session's
                // accumulator is stale, and a resume must not start out
                // believing the hiker is still standing where they stopped.
                isStationary: isCapturingFixes && accumulator.isStationary,
                isAutoPaused: autoPause.isPaused
            )
        )
        energyProfile = profile
        return profile
    }

    /// What the recording screen says about the track's feed, or `nil` while it
    /// has none. ``isCapturingFixes`` alone would not tell: it is true of a
    /// Start with no session yet, and false of an auto-pause, which keeps the
    /// feed.
    var energyNotice: String? {
        guard sessionStartedAt != nil, isCapturingFixes || isAutoPaused else { return nil }
        return energyProfile.reason
    }

    /// Re-evaluates and pushes the result at the location source, which
    /// returns without touching Core Location when nothing changed: see
    /// ``SystemRecordingLocationSource/apply(_:)``.
    func updateEnergyProfile() {
        // An auto-pause keeps its feed, so Low Power Mode arriving during one
        // is still heard.
        guard isCapturingFixes || autoPause.isPaused else { return }
        source.apply(resolvedEnergyProfile())
    }

    /// Re-evaluates the profile at every change of the power state, for the
    /// rest of the recorder's life. The first value is the current one, not a
    /// change.
    func observePowerState() {
        powerStateObservation?.cancel()
        let monitor = powerMonitor
        powerStateObservation = Task { [weak self] in
            for await _ in observedValues({ monitor.state }).dropFirst() {
                guard let self else { return }
                updateEnergyProfile()
            }
        }
    }
}
