//
//  BackgroundTrackingOutcome.swift
//  OpenHikes
//
//  What the background-tracking switch is allowed to claim.
//

/// What ``BackgroundTrailTracker/setEnabled(_:)`` came to, so that the switch
/// never stays on over a feature that cannot run.
nonisolated enum BackgroundTrackingOutcome: Equatable {
    /// A system prompt is up, and its answer arrives later. Not a failure: a
    /// switch that turned itself off under the prompt would be answering it for
    /// the hiker.
    case awaitingPrompt
    /// Always access is refused, and only the Settings app can change that.
    case needsSettings
    /// The switch means what it says: armed, or stood down.
    case settled
}
