//
//  HikeRecorder+State.swift
//  OpenHikes
//
//  Supporting types for HikeRecorder: failure cases, location authorization,
//  source protocols, recovery summary, trail-graph prefetch retry state, and
//  the pending-save state.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesShared
import os
import SwiftData

nonisolated enum RecordingFailure: LocalizedError, Equatable, Sendable {
    /// A Start refused by ``HikeRecorder/refusesStartOverKeptWalk()``. The
    /// whole sentence is the description, because the alert and the watch show
    /// the description alone.
    case lastRecordingUnsaved
    case locationDenied
    case preciseLocationRequired
    case save
    case storage
    case storageUnavailable
    case tooShort

    var errorDescription: String? {
        switch self {
        case .lastRecordingUnsaved: String(
            localized: """
                Quit and reopen OpenHikes to save your last recording, \
                or delete that hike to record a new one.
                """
        )
        case .locationDenied: String(localized: "Location access is needed to record a hike.")
        case .preciseLocationRequired: String(localized: "Precise Location is needed to record a hike.")
        case .save: String(localized: "The recorded hike couldn’t be saved.")
        case .storage: String(localized: "The recording could not be written safely.")
        case .storageUnavailable: String(localized: "The recording journal couldn’t be created.")
        case .tooShort: String(localized: "This recording has only one track point.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .lastRecordingUnsaved: nil
        case .locationDenied: String(localized: "Allow location access in Settings, then try again.")
        case .preciseLocationRequired: String(localized: "Turn on Precise Location for OpenHikes in Settings.")
        case .save, .storage, .storageUnavailable:
            String(localized: "Check that the device has storage available, then try again.")
        case .tooShort: String(localized: "A hike needs at least two points to have a route.")
        }
    }

    /// This failure, with the error behind it in the log. The hiker is never
    /// told that one: the system's words are a developer's.
    func logging(_ error: any Error) -> Self {
        HikeRecorder.logger.error(
            "Recording failure, \(String(describing: self), privacy: .public): \(error.publicLogText, privacy: .public)"
        )
        return self
    }
}

enum RecordingLocationAuthorization: Equatable {
    case authorized
    case denied
    case notDetermined
}

protocol RecordingLocationSource: AnyObject {
    var authorization: RecordingLocationAuthorization { get }
    var hasFullAccuracy: Bool { get }
    var sourceDelegate: CLLocationManagerDelegate? { get set }

    func requestWhenInUseAuthorization()
    func requestTemporaryFullAccuracy() async
    func startRecordingUpdates(profile: RecordingEnergyProfile)
    /// Re-configures a running session, because the profile changes during a
    /// hike. Restarting updates instead would drop the background activity
    /// session.
    func apply(_ profile: RecordingEnergyProfile)
    func stopRecordingUpdates()
    /// Swaps a paused recording's delivery for the cheapest one that still
    /// notices the hiker has set off again.
    ///
    /// Started only when something will read it: see
    /// ``MovementReminderController/recordingDidPause(at:on:)``. A pause with
    /// reminders off stops the sensors outright.
    func startMovementWatch()
    func stopMovementWatch()
    /// Ends a background activity session that a previous launch died without
    /// stopping. ``stopRecordingUpdates()`` releases one this process holds;
    /// nothing in memory points at this one.
    func releaseOrphanedBackgroundActivity()
}

extension RecordingLocationSource {
    /// So that a stub need not model the energy profile.
    func apply(_ profile: RecordingEnergyProfile) {
        // Nothing to do: the default is to ignore the profile entirely.
    }

    /// A source with no background activity session has none to orphan.
    func releaseOrphanedBackgroundActivity() {
        // Nothing to do: the default source holds no background session.
    }

    /// A source that models one feed keeps delivering it, which is what a
    /// suite driving fixes into a paused recorder wants.
    func startMovementWatch() {
        // Nothing to do: the default source has one delivery mode.
    }

    func stopMovementWatch() {
        // Nothing to do, for the same reason.
    }
}

final class SystemRecordingLocationSource: RecordingLocationSource {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "RecordingLocation"
    )

    private let manager: CLLocationManager
    /// Where the Always half of a pause's watch is asked for. The app has one
    /// significant-change registration, so `manager` never starts or stops it
    /// itself: see ``SignificantLocationRegistration``.
    private let movementWatch: any SignificantLocationMonitor
    /// The profile last pushed at `CLLocationManager`. Conditions are checked
    /// on every accepted fix, and an unchanged answer must cost no call into
    /// the location daemon.
    private var appliedProfile: RecordingEnergyProfile?

    #if os(iOS)
    /// The outstanding background activity session, held so it can be
    /// invalidated when recording stops. See ``startBackgroundActivitySession()``.
    private var backgroundSession: CLBackgroundActivitySession?
    /// Drains that session's diagnostics for as long as it is held.
    private var sessionDiagnostics: Task<Void, Never>?
    #endif

    /// - Parameter movementWatch: the pause's client of the launch's
    ///   ``SignificantLocationRegistration``; `nil` where nothing else uses
    ///   that registration, as in a preview.
    init(
        manager: CLLocationManager = CLLocationManager(),
        movementWatch: (any SignificantLocationMonitor)? = nil
    ) {
        self.manager = manager
        self.movementWatch = movementWatch ?? manager
    }

    /// The launch's source. Its client answers from `manager`, so the
    /// authorization a pause goes by is the one this source's delegate hears
    /// change.
    convenience init(registration: SignificantLocationRegistration) {
        let ownManager = CLLocationManager()
        self.init(
            manager: ownManager,
            movementWatch: registration.client(for: .pausedRecording, monitor: ownManager)
        )
    }

    var authorization: RecordingLocationAuthorization {
        switch manager.authorizationStatus {
        case .notDetermined: .notDetermined
        case .authorizedAlways, .authorizedWhenInUse: .authorized
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    var hasFullAccuracy: Bool {
        #if os(iOS)
        manager.accuracyAuthorization == .fullAccuracy
        #else
        true
        #endif
    }

    var sourceDelegate: CLLocationManagerDelegate? {
        get { manager.delegate }
        set { manager.delegate = newValue }
    }

    func requestWhenInUseAuthorization() {
        manager.requestWhenInUseAuthorization()
    }

    func requestTemporaryFullAccuracy() async {
        #if os(iOS)
        guard manager.accuracyAuthorization == .reducedAccuracy else { return }
        do {
            try await manager.requestTemporaryFullAccuracyAuthorization(
                withPurposeKey: LocationPurposeKey.recordHike
            )
        } catch {
            Self.logger.error(
                "Temporary full-accuracy request failed: \(error.localizedDescription, privacy: .public)"
            )
        }
        #endif
    }

    func startRecordingUpdates(profile: RecordingEnergyProfile) {
        // Starting a recording feed ends a pause's watch, one armed by an
        // earlier launch included. The paused watch is itself started through
        // here.
        if profile != .pausedWatch { stopMovementWatch() }
        manager.activityType = .fitness
        // Core Location's own pause does not resume by itself: a hike that
        // paused at a summit view could stay paused for the descent.
        // ``RecordingEnergyPolicy`` widens the distance filter instead, which
        // never stops delivery.
        manager.pausesLocationUpdatesAutomatically = false
        #if os(iOS)
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        startBackgroundActivitySession()
        #endif
        apply(profile)
        manager.startUpdatingLocation()
    }

    func apply(_ profile: RecordingEnergyProfile) {
        guard profile != appliedProfile else { return }
        appliedProfile = profile
        manager.desiredAccuracy = profile.desiredAccuracy
        manager.distanceFilter = profile.distanceFilter
    }

    func stopRecordingUpdates() {
        stopMovementWatch()
        manager.stopUpdatingLocation()
        appliedProfile = nil
        #if os(iOS)
        endBackgroundActivitySession()
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        #endif
    }

    /// Watches a pause by what this hiker's authorization allows.
    ///
    /// Always: significant location changes, which cost nothing, wake or
    /// relaunch the process, and arrive about every 500 m, the distance
    /// ``MovementReminderPolicy/awayMeters`` is written against. The feed, the
    /// background mode, the activity session and the status indicator all go.
    ///
    /// When in use: the feed keeps running at
    /// ``RecordingEnergyProfile/pausedWatch``, because an app that stops
    /// updating location is suspended and notices nothing.
    func startMovementWatch() {
        #if os(iOS)
        guard movementWatch.isAlwaysAuthorized else {
            // Started, not merely reconfigured: a session recovered into a
            // pause has no feed running, and `apply` alone would never
            // deliver.
            startRecordingUpdates(profile: .pausedWatch)
            return
        }
        manager.stopUpdatingLocation()
        appliedProfile = nil
        endBackgroundActivitySession()
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        movementWatch.startSignificantLocationUpdates()
        #endif
    }

    /// Unconditional on purpose. Significant-change monitoring outlives the
    /// process that armed it, so a launch that died during a pause leaves one
    /// no object here is holding, and a flag for "this process started one"
    /// would be false exactly when it has to be cleared. The registration
    /// drops a wish that changes nothing.
    func stopMovementWatch() {
        movementWatch.stopSignificantLocationUpdates()
    }

    /// Reclaims the session a previous launch left outstanding, then ends it.
    ///
    /// A session outlives the process that created it, so a launch that does
    /// not resume has no reference to invalidate. Constructing one reclaims
    /// the outstanding session instead of opening a second, and invalidating
    /// it ends the real one. Without this the location pill stays up for a
    /// recording the app is not continuing.
    func releaseOrphanedBackgroundActivity() {
        #if os(iOS)
        // A session this process holds belongs to a live recording, so it ends
        // with the location updates, never by itself.
        guard backgroundSession == nil else {
            stopRecordingUpdates()
            return
        }
        // Without the authorization that created it, constructing a session
        // would prompt for location at launch.
        guard authorization == .authorized else { return }
        CLBackgroundActivitySession().invalidate()
        #endif
    }

    #if os(iOS)
    /// Ends the session this process holds, if any, for a stop and a pause
    /// alike. The diagnostics task goes first: left running, it waits on a
    /// session that never reports again.
    private func endBackgroundActivitySession() {
        sessionDiagnostics?.cancel()
        sessionDiagnostics = nil
        backgroundSession?.invalidate()
        backgroundSession = nil
    }

    /// Starts, or after a relaunch reclaims, the session that keeps this app
    /// in use for as long as it is recording.
    ///
    /// It is additive to `allowsBackgroundLocationUpdates`, which still
    /// permits delivery: dropping that flag would stop background recording
    /// silently, and no simulator run would catch it. The session keeps
    /// When-In-Use authorization applying once the screen locks, and makes the
    /// status indicator lead back to the app.
    ///
    /// Core Location keeps a session across a relaunch only for an app that
    /// claims it at once. `HikeRecorder.init` starts journal recovery, whose
    /// resume path calls `startRecordingUpdates(profile:)`, so the claim lands
    /// on that launch.
    private func startBackgroundActivitySession() {
        // A second session could not be held here to invalidate when recording
        // stops.
        guard backgroundSession == nil else { return }
        let session = CLBackgroundActivitySession()
        backgroundSession = session
        // Asked here, never inside the drain: a Mac's overlay has none of the
        // diagnostics, and entering the drain already looks up their types.
        guard !ProcessInfo.processInfo.isiOSAppOnMac else { return }
        sessionDiagnostics = Task { await Self.logDiagnostics(of: session) }
    }

    /// Logs why Core Location says a session has stopped counting as in use,
    /// in release builds too: nothing else can explain a hike that stopped
    /// recording.
    ///
    /// Never entered on a Mac, whose Core Location overlay lacks the
    /// diagnostics. The caller asks, because this function looks up the
    /// metadata of `Diagnostic` as it is entered (*The Mac* in AGENTS.md).
    private static func logDiagnostics(of session: CLBackgroundActivitySession) async {
        do {
            for try await diagnostic in session.diagnostics {
                guard diagnostic.authorizationDenied
                    || diagnostic.authorizationDeniedGlobally
                    || diagnostic.authorizationRestricted
                    || diagnostic.insufficientlyInUse
                    || diagnostic.serviceSessionRequired
                else { continue }
                logger.error(
                    """
                    Background recording session suspended — \
                    denied: \(diagnostic.authorizationDenied, privacy: .public), \
                    deniedGlobally: \(diagnostic.authorizationDeniedGlobally, privacy: .public), \
                    restricted: \(diagnostic.authorizationRestricted, privacy: .public), \
                    insufficientlyInUse: \(diagnostic.insufficientlyInUse, privacy: .public), \
                    serviceSessionRequired: \(diagnostic.serviceSessionRequired, privacy: .public)
                    """
                )
            }
        } catch {
            logger.error(
                "Background session diagnostics ended: \(error.localizedDescription, privacy: .public)"
            )
        }
    }
    #endif
}

nonisolated struct RecordingRecoverySummary: Equatable, Sendable {
    let startedAt: Date
    let lastUpdatedAt: Date
    let distanceMeters: Double
    let pointCount: Int
}

nonisolated struct TrailGraphPrefetchRetryPolicy: Sendable {
    static let standard = Self()

    private enum Defaults {
        static let initialDelay: TimeInterval = 30
        static let maximumDelay: TimeInterval = 15 * 60
        static let jitterFraction = 0.25
    }

    let initialDelay: TimeInterval
    let maximumDelay: TimeInterval
    let jitterFraction: Double

    init(
        initialDelay: TimeInterval = Defaults.initialDelay,
        maximumDelay: TimeInterval = Defaults.maximumDelay,
        jitterFraction: Double = Defaults.jitterFraction
    ) {
        let resolvedInitialDelay = max(0, initialDelay)
        self.initialDelay = resolvedInitialDelay
        self.maximumDelay = max(resolvedInitialDelay, maximumDelay)
        self.jitterFraction = max(0, jitterFraction)
    }

    func delay(afterFailures failures: Int, jitter: Double) -> TimeInterval {
        let exponent = (failures - 1).clamped(to: 0...30)
        let baseDelay = min(
            maximumDelay,
            initialDelay * pow(2, Double(exponent))
        )
        let boundedJitter = jitter.clamped(to: 0...1)
        return min(
            maximumDelay,
            baseDelay * (1 + jitterFraction * boundedJitter)
        )
    }
}

enum TrailGraphPrefetchState: Equatable {
    case fetching
    case loaded
    case waiting(failures: Int, retryAt: Date)
}

nonisolated struct PendingPreparedSave: Sendable {
    let session: TrackJournalSession
    let prepared: PreparedRecording
    let customName: String?
}
