//
//  TrailRegionMonitor+CoreLocation.swift
//  OpenHikes
//
//  `CLMonitor` as the tracker's region monitor.
//

import CoreLocation
import Foundation
import os

/// The one region monitor a process may have, because the app, a preview and a
/// hosted test bundle can each build a tracker, and a second `CLMonitor` takes
/// the app down: see ``CoreLocationTrailRegionMonitor``.
///
/// Dormant for a launch without live location, so that a hosted run registers
/// no real geofence.
nonisolated enum SystemTrailRegionMonitor {
    static let shared: any TrailRegionMonitor = AppLaunchEnvironment.usesLiveLocation
        ? CoreLocationTrailRegionMonitor()
        : DormantTrailRegionMonitor()
}

actor CoreLocationTrailRegionMonitor: TrailRegionMonitor {
    /// The system stores the conditions under this name. Changing it would
    /// leave the ones registered under the old name behind, with nothing to
    /// receive their events.
    private static let monitorName = "OpenHikesTrailProximity"
    /// A constant and not the hike's id, which would leave the previous trail's
    /// condition registered at each selection.
    private static let conditionIdentifier = "trackedTrail"

    private static let log = Logger(subsystem: "OpenHikes", category: "TrailRegion")

    /// The one open monitor, opened on first use. Opening it is what makes an
    /// event pending from the crossing that relaunched the process deliverable.
    ///
    /// A second `CLMonitor` under a name already in use throws an Objective-C
    /// exception, which Swift cannot catch, so the app dies. ``AsyncOnce`` and
    /// not a `CLMonitor?` filled in around the `await`, because the actor is
    /// not held across it, and a launch's region work and a selection's can ask
    /// at the same time.
    private let monitor = AsyncOnce {
        await CLMonitor(CoreLocationTrailRegionMonitor.monitorName)
    }
    private var eventLoop: Task<Void, Never>?
    /// Where events go. Read for each event and not captured by the loop, which
    /// outlives any one tracker.
    private var onChange: (@MainActor @Sendable (TrailRegionState) -> Void)?

    deinit { eventLoop?.cancel() }

    func setRegion(_ region: TrailRegion?) async {
        let opened = await openMonitor()
        // Removing an identifier the monitor does not hold does nothing.
        await opened.remove(Self.conditionIdentifier)
        guard let region else { return }
        await opened.add(
            CLMonitor.CircularGeographicCondition(center: region.center, radius: region.radiusMeters),
            identifier: Self.conditionIdentifier
        )
    }

    func currentState() async -> TrailRegionState {
        let opened = await openMonitor()
        guard let record = await opened.record(for: Self.conditionIdentifier) else { return .unknown }
        return TrailRegionState(record.lastEvent.state)
    }

    func startObserving(_ onChange: @escaping @MainActor @Sendable (TrailRegionState) -> Void) async {
        self.onChange = onChange
        // One loop per process, whoever is listening to it.
        guard eventLoop == nil else { return }
        let opened = await openMonitor()
        eventLoop = Task { [weak self] in
            do {
                for try await event in await opened.events {
                    guard event.identifier == Self.conditionIdentifier else { continue }
                    await self?.deliver(TrailRegionState(event.state))
                }
            } catch {
                // The sequence ends when the monitor goes away, which means the
                // process is going too.
                Self.log.error("Trail region events ended: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func deliver(_ state: TrailRegionState) async {
        await onChange?(state)
    }

    private func openMonitor() async -> CLMonitor {
        await monitor.value
    }
}

nonisolated private extension TrailRegionState {
    /// `unmonitored` joins `unknown`: a condition the system has stopped
    /// watching says nothing about where the phone is.
    init(_ state: CLMonitor.Event.State) {
        switch state {
        case .satisfied: self = .inside
        case .unsatisfied: self = .outside
        default: self = .unknown
        }
    }
}
