//
//  RecordingSensors.swift
//  OpenHikes
//
//  Optional motion-sensor inputs used by recording. A missing barometer or
//  pedometer must reduce matching quality, never make a hike impossible to
//  save.
//

import CoreLocation
import CoreMotion
import Foundation
import OpenHikesShared
import os

protocol RecordingElevationSource: AnyObject {
    var isAvailable: Bool { get }

    func start(
        deliveringRelativeAltitude handler: @escaping @Sendable (Double) -> Void
    )
    func stop()
}

final class SystemRecordingElevationSource: RecordingElevationSource {
    /// `nonisolated` because CoreMotion's queue logs through it.
    nonisolated private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "RecordingElevation"
    )

    private let altimeter = CMAltimeter()
    private let queue: OperationQueue = {
        let delivery = OperationQueue()
        delivery.name = "OpenHikes.recording-altimeter"
        delivery.qualityOfService = .utility
        delivery.maxConcurrentOperationCount = 1
        return delivery
    }()

    var isAvailable: Bool {
        CMAltimeter.isRelativeAltitudeAvailable()
    }

    func start(
        deliveringRelativeAltitude handler: @escaping @Sendable (Double) -> Void
    ) {
        guard isAvailable else { return }
        altimeter.stopRelativeAltitudeUpdates()
        // `@Sendable` is load-bearing. `CMAltitudeHandler` is imported without
        // it, so the closure would be main-actor isolated, and CoreMotion's
        // first delivery on `queue` would trap: a crash as the recording
        // starts, whether Motion & Fitness was granted or refused.
        altimeter.startRelativeAltitudeUpdates(to: queue) { @Sendable data, error in
            if let error {
                Self.logger.error(
                    "Barometer update failed: \(error.localizedDescription, privacy: .public)"
                )
                return
            }
            guard let data else { return }
            handler(data.relativeAltitude.doubleValue)
        }
    }

    func stop() {
        altimeter.stopRelativeAltitudeUpdates()
    }
}

nonisolated enum RecordingMotionState: Equatable, Sendable {
    case nonPedestrian
    case pedestrian
    case stationary
    case unknown
}

protocol RecordingMotionSource: AnyObject {
    var isAvailable: Bool { get }

    func start(
        deliveringState handler: @escaping @Sendable (
            RecordingMotionState
        ) -> Void
    )
    func stop()
}

final class SystemRecordingMotionSource: RecordingMotionSource {
    private let manager = CMMotionActivityManager()
    private let queue: OperationQueue = {
        let delivery = OperationQueue()
        delivery.name = "OpenHikes.recording-motion"
        delivery.qualityOfService = .utility
        delivery.maxConcurrentOperationCount = 1
        return delivery
    }()

    var isAvailable: Bool {
        CMMotionActivityManager.isActivityAvailable()
    }

    func start(
        deliveringState handler: @escaping @Sendable (
            RecordingMotionState
        ) -> Void
    ) {
        guard isAvailable else { return }
        manager.stopActivityUpdates()
        // `@Sendable` for the same reason as the altimeter above.
        manager.startActivityUpdates(to: queue) { @Sendable activity in
            guard let activity else {
                handler(.unknown)
                return
            }
            handler(Self.state(for: activity))
        }
    }

    func stop() {
        manager.stopActivityUpdates()
    }

    nonisolated private static func state(
        for activity: CMMotionActivity
    ) -> RecordingMotionState {
        guard activity.confidence != .low else { return .unknown }
        if activity.automotive || activity.cycling { return .nonPedestrian }
        if activity.walking || activity.running { return .pedestrian }
        if activity.stationary { return .stationary }
        return .unknown
    }
}

/// Slow GPS anchoring plus fast barometric deltas. The barometer supplies the
/// profile's shape, and valid GPS altitude keeps weather drift from moving the
/// whole recording.
nonisolated struct RecordingElevationFilter: Sendable {
    static let gpsCorrectionWeight = 0.02

    /// The GPS altitude a fix may contribute, or `nil` when its vertical
    /// accuracy is missing or too loose to trust, or the altitude isn't a
    /// number. ``RecordingPoint`` takes its elevation by this too when no
    /// barometer is running.
    static func trustedAltitude(of location: CLLocation) -> CLLocationDistance? {
        AltitudePolicy.trustedAltitude(location.altitude, verticalAccuracy: location.verticalAccuracy)
    }

    private var latestRelativeAltitude: Double?
    private var relativeAnchor: Double?
    private var elevationAnchor: Double?

    /// Whether the heights this gives are the barometer's, which are steady
    /// from one fix to the next, or GPS altitudes, which wander by more than a
    /// storey while the receiver lies still. Auto-Pause reads only the first
    /// kind (``AutoPausePolicy/stopHeightMeters``).
    var isBarometric: Bool { latestRelativeAltitude != nil }

    mutating func reset() {
        restart(at: nil)
    }

    mutating func restart(at elevation: Double?) {
        latestRelativeAltitude = nil
        relativeAnchor = nil
        elevationAnchor = elevation
    }

    mutating func update(relativeAltitude: Double) {
        guard relativeAltitude.isFinite else { return }
        latestRelativeAltitude = relativeAltitude
    }

    mutating func elevation(for location: CLLocation) -> Double? {
        let gpsAltitude = Self.trustedAltitude(of: location)
        guard let relativeAltitude = latestRelativeAltitude else { return gpsAltitude }
        // Nothing to measure from until GPS gives a trusted height once or a height was carried in.
        guard let anchor = elevationAnchor ?? gpsAltitude else { return nil }
        var fused = anchor + relativeAltitude - (relativeAnchor ?? relativeAltitude)
        if let gpsAltitude { fused += (gpsAltitude - fused) * Self.gpsCorrectionWeight }
        // Both on every fix: moving only the relative one while GPS is untrusted loses that climb.
        relativeAnchor = relativeAltitude
        elevationAnchor = fused
        return fused
    }
}

nonisolated protocol RecordingDistanceEvidenceSource: Sendable {
    func distance(from start: Date, to end: Date) async -> Double?
}

actor SystemPedometerDistanceSource: RecordingDistanceEvidenceSource {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "RecordingPedometer"
    )

    private let pedometer = CMPedometer()

    func distance(from start: Date, to end: Date) async -> Double? {
        guard end > start else { return nil }
        guard CMPedometer.isDistanceAvailable() else { return nil }
        return await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: start, to: end) { data, error in
                if let error {
                    Self.logger.error(
                        "Pedometer query failed: \(error.localizedDescription, privacy: .public)"
                    )
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: data?.distance?.doubleValue)
            }
        }
    }
}
