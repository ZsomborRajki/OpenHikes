//
//  PowerStateMonitor.swift
//  OpenHikes
//
//  The two signals the system gives an app about how much energy it should be
//  spending, published twice. Views and ``HikeRecorder`` observe
//  ``PowerStateMonitor/state`` on the main actor. ``TileCache`` decides per
//  tile on a background queue and cannot hop to ask, so every change is also
//  pushed into ``PowerState/current``.
//

import Foundation
import Observation
import Synchronization

nonisolated struct PowerState: Equatable, Sendable {
    var isLowPowerModeEnabled = false
    var thermalState: ProcessInfo.ThermalState = .nominal

    init(
        isLowPowerModeEnabled: Bool = false,
        thermalState: ProcessInfo.ThermalState = .nominal
    ) {
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.thermalState = thermalState
    }

    /// What the system reports right now. Reading `ProcessInfo` is a real
    /// call, not a field access, so a hot path reads the snapshot below.
    static func reported() -> Self {
        let info = ProcessInfo.processInfo
        return Self(
            isLowPowerModeEnabled: info.isLowPowerModeEnabled,
            thermalState: info.thermalState
        )
    }

    /// The last state a ``PowerStateMonitor`` observed, readable from any
    /// thread. Until there is one, nothing is asking for less.
    private static let snapshot = Mutex(Self())

    static var current: Self { snapshot.withLock { $0 } }

    static func publish(_ state: Self) {
        snapshot.withLock { $0 = state }
    }

    var isConserving: Bool {
        isLowPowerModeEnabled || RecordingEnergyPolicy.conserves(thermalState)
    }
}

@Observable
final class PowerStateMonitor {
    private(set) var state: PowerState

    /// Injectable, because a simulator can produce neither a thermal
    /// escalation nor Low Power Mode on demand.
    @ObservationIgnored private let read: @Sendable () -> PowerState
    @ObservationIgnored private var observations: [NotificationObservation] = []

    init(
        read: @escaping @Sendable () -> PowerState = { PowerState.reported() },
        notificationCenter: NotificationCenter = .default,
        observesNotifications: Bool = true
    ) {
        self.read = read
        let initial = read()
        state = initial
        PowerState.publish(initial)
        guard observesNotifications else { return }
        observe(.NSProcessInfoPowerStateDidChange, on: notificationCenter)
        observe(ProcessInfo.thermalStateDidChangeNotification, on: notificationCenter)
    }

    /// Re-reads the system and republishes if anything moved. A test hands in
    /// a mutable reader and calls this.
    @discardableResult func refresh() -> Bool {
        let next = read()
        guard next != state else { return false }
        state = next
        PowerState.publish(next)
        return true
    }

    private func observe(_ name: Notification.Name, on center: NotificationCenter) {
        // Both notifications are posted on an arbitrary queue, so the hop to
        // the main actor is explicit.
        observations.append(NotificationObservation(name, on: center) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        })
    }
}
