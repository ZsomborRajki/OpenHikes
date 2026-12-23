//
//  TrailRegionMonitor.swift
//  OpenHikes
//
//  The seam between the arming decision and `CLMonitor`, which is behind
//  ``CoreLocationTrailRegionMonitor``.
//

import Foundation

/// What the system says about the registered region.
nonisolated enum TrailRegionState: Sendable {
    case inside
    /// The one answer that stands monitoring down.
    case outside
    /// No condition is registered, none has been evaluated yet, or the system
    /// has stopped watching it. Monitoring stays armed: a wrong wake costs some
    /// battery, and a wrong stand-down costs a hiker the walk's coverage while
    /// the phone is in a pocket.
    case unknown
}

/// Registers one region with the system and reports what it says about it.
nonisolated protocol TrailRegionMonitor: Sendable {
    /// Replaces whatever was registered, or removes it for `nil`. A new
    /// condition starts at ``TrailRegionState/unknown``.
    func setRegion(_ region: TrailRegion?) async

    /// The system's current answer: on a launch, the one an earlier process's
    /// registration has accrued. Asking costs no location request.
    func currentState() async -> TrailRegionState

    /// Starts delivering changes, an event pending from the crossing that
    /// relaunched this process included.
    ///
    /// - Parameter onChange: called on the main actor, once for each event.
    func startObserving(_ onChange: @escaping @MainActor @Sendable (TrailRegionState) -> Void) async
}
