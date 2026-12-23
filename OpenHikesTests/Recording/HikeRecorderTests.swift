//
//  HikeRecorderTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

final class StubRecordingLocationSource: RecordingLocationSource {
    var authorization: RecordingLocationAuthorization = .authorized
    var hasFullAccuracy = true
    weak var delegateObject: AnyObject?

    private(set) var startCount = 0
    private(set) var stopCount = 0
    /// What a pause did with the location feed. Counted rather than inferred
    /// from ``stopCount``, because the whole question a pause now answers is
    /// *which* of the two it did.
    private(set) var movementWatchStarts = 0
    private(set) var movementWatchStops = 0
    private(set) var releaseOrphanedBackgroundActivityCount = 0
    private(set) var authorizationRequests = 0
    private(set) var fullAccuracyRequests = 0
    /// Every profile the recorder pushed, in order, so a test can assert the
    /// GPS was actually reconfigured rather than that the policy merely
    /// returned a different value.
    private(set) var appliedProfiles: [RecordingEnergyProfile] = []

    var currentProfile: RecordingEnergyProfile? { appliedProfiles.last }

    var sourceDelegate: CLLocationManagerDelegate? {
        get { delegateObject as? CLLocationManagerDelegate }
        set { delegateObject = newValue }
    }

    func requestWhenInUseAuthorization() {
        authorizationRequests += 1
    }

    /// When set, a precision request stays unanswered until
    /// ``answerFullAccuracyRequests(granted:)`` — the system sheet, left up
    /// while the hiker does something else.
    var holdsFullAccuracyRequests = false
    private var heldFullAccuracyRequests: [CheckedContinuation<Void, Never>] = []

    func requestTemporaryFullAccuracy() async {
        fullAccuracyRequests += 1
        guard holdsFullAccuracyRequests else { return }
        await withCheckedContinuation { continuation in
            heldFullAccuracyRequests.append(continuation)
        }
    }

    /// Answers every held precision request at once, as the one system sheet
    /// does for every caller waiting on it.
    func answerFullAccuracyRequests(granted: Bool) {
        hasFullAccuracy = granted
        let held = heldFullAccuracyRequests
        heldFullAccuracyRequests = []
        for continuation in held {
            continuation.resume()
        }
    }

    func startRecordingUpdates(profile: RecordingEnergyProfile) {
        startCount += 1
        apply(profile)
    }

    func apply(_ profile: RecordingEnergyProfile) {
        guard profile != appliedProfiles.last else { return }
        appliedProfiles.append(profile)
    }

    func stopRecordingUpdates() {
        stopCount += 1
    }

    func releaseOrphanedBackgroundActivity() {
        releaseOrphanedBackgroundActivityCount += 1
    }

    /// Deliberately keeps delivering, unlike the system source: a suite that
    /// drives fixes into a paused recorder is testing what the watch is for,
    /// and modelling the real feed swap would only stop it doing so.
    func startMovementWatch() {
        movementWatchStarts += 1
    }

    func stopMovementWatch() {
        movementWatchStops += 1
    }

    func deliver(_ location: CLLocation) {
        deliver([location])
    }

    func deliver(_ locations: [CLLocation]) {
        sourceDelegate?.locationManager?(
            CLLocationManager(),
            didUpdateLocations: locations
        )
    }

}

final class StubRecordingElevationSource: RecordingElevationSource {
    var isAvailable = true
    private var handler: (@Sendable (Double) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start(
        deliveringRelativeAltitude handler: @escaping @Sendable (Double) -> Void
    ) {
        startCount += 1
        self.handler = handler
    }

    func stop() {
        stopCount += 1
        handler = nil
    }

    func deliver(_ relativeAltitude: Double) {
        handler?(relativeAltitude)
    }
}

final class StubRecordingMotionSource: RecordingMotionSource {
    var isAvailable = true
    private var handler: (@Sendable (RecordingMotionState) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start(
        deliveringState handler: @escaping @Sendable (
            RecordingMotionState
        ) -> Void
    ) {
        startCount += 1
        self.handler = handler
    }

    func stop() {
        stopCount += 1
        handler = nil
    }

    func deliver(_ state: RecordingMotionState) {
        handler?(state)
    }
}

struct InjectedPersistenceError: LocalizedError {
    var errorDescription: String? {
        "Injected persistence failure."
    }
}

final class ScriptedModelContextSaver {
    private var failedSaveNumbers: Set<Int>
    private(set) var saveCount = 0

    init(failedSaveNumbers: Set<Int>) {
        self.failedSaveNumbers = failedSaveNumbers
    }

    func save(_ context: ModelContext) throws {
        saveCount += 1
        if failedSaveNumbers.remove(saveCount) != nil { throw InjectedPersistenceError() }
        try context.save()
    }
}

actor StubRecordingSharedStateStore:
    RecordingSharedStateStoring {
    private var snapshots: [SharedRecordingSnapshot] = []
    private var reloadFlags: [Bool] = []
    private var fixes: [SharedRecordingFix] = []
    private var removedFixIDs: Set<UUID> = []
    private var clearedSessionIDs: [UUID?] = []

    func save(
        _ snapshot: SharedRecordingSnapshot,
        reloadWidget: Bool
    ) {
        snapshots.append(snapshot)
        reloadFlags.append(reloadWidget)
    }

    func clear(sessionID: UUID?) {
        clearedSessionIDs.append(sessionID)
        if let sessionID {
            fixes.removeAll { $0.sessionID == sessionID }
        } else {
            fixes.removeAll()
        }
    }

    func pendingFixes(
        for sessionID: UUID
    ) -> [SharedRecordingFix] {
        fixes.filter { $0.sessionID == sessionID }
    }

    func removePendingFixes(ids: Set<UUID>) {
        removedFixIDs.formUnion(ids)
        fixes.removeAll { ids.contains($0.id) }
    }

    func setPendingFixes(_ fixes: [SharedRecordingFix]) {
        self.fixes = fixes
    }

    func savedSnapshots() -> [SharedRecordingSnapshot] {
        snapshots
    }

    func widgetReloadFlags() -> [Bool] {
        reloadFlags
    }

    func removedIDs() -> Set<UUID> {
        removedFixIDs
    }

    func clearCalls() -> [UUID?] {
        clearedSessionIDs
    }
}

actor BlockingClearRecordingSharedStateStore:
    RecordingSharedStateStoring {
    private(set) var clearStarted = false
    private var clearContinuation: CheckedContinuation<Void, Never>?

    func save(
        _ snapshot: SharedRecordingSnapshot,
        reloadWidget: Bool
    ) { /* no-op stub */ }

    func clear(sessionID: UUID?) async {
        clearStarted = true
        await withCheckedContinuation { continuation in
            clearContinuation = continuation
        }
    }

    func pendingFixes(
        for sessionID: UUID
    ) -> [SharedRecordingFix] {
        []
    }

    func removePendingFixes(ids: Set<UUID>) { /* no-op stub */ }

    nonisolated func waitForClearToStart(sourceLocation: SourceLocation = #_sourceLocation) async {
        await settleDelegateHop(until: "the shared state to start clearing", sourceLocation: sourceLocation) {
            await self.clearStarted
        }
    }

    func releaseClear() {
        clearContinuation?.resume()
        clearContinuation = nil
    }
}

@Suite("Hike recorder")
final class HikeRecorderTests {
    let container: ModelContainer
    let context: ModelContext
    let source = StubRecordingLocationSource()
    let clock = TestClock()
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(
            "recording-sandbox-\(UUID().uuidString)",
            isDirectory: true
        )
    // periphery:ignore - the strong reference that keeps the recorder alive
    // for the length of the test; never read back.
    var recorder: HikeRecorder?

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    func makeRecorder(
        elevationSource: (any RecordingElevationSource)? = nil,
        motionSource: (any RecordingMotionSource)? = nil,
        trailGraphProvider: (any TrailGraphProviding)? = nil,
        trailGraphRetryPolicy: TrailGraphPrefetchRetryPolicy = .standard,
        trailGraphRetryJitter: @escaping @Sendable () -> Double = {
            Double.random(in: 0...1)
        },
        trailGraphNetworkDecision: @escaping @Sendable (
            TileFetchPurpose
        ) -> TileNetworkDecision = { _ in .allowed },
        sharedStateStore: (any RecordingSharedStateStoring)? = nil,
        liveActivityController: HikeLiveActivityController? = nil,
        movementReminders: MovementReminderController? = nil,
        placeNames: (any RecordingPlaceNaming)? = nil,
        automaticallyRecovers: Bool = false,
        powerMonitor: PowerStateMonitor? = nil,
        saveModelContext: @escaping (ModelContext) throws -> Void = { context in
            try context.save()
        },
        photoStore: HikePhotoStore = .shared,
        openJournalHandle: @escaping @Sendable (URL) throws -> any TrackJournalHandle = { url in
            try FileHandle(forWritingTo: url)
        },
        autoPause: Bool = false,
        autoPauseEvidence: (@Sendable (AutoPauseEvidence.Record) -> Void)? = nil,
        configureDefaults: (UserDefaults) -> Void = { _ in /* no-op */ }
    ) -> HikeRecorder {
        let defaults = UserDefaults(
            suiteName: "hike-recorder-settings-\(UUID().uuidString)"
        ) ?? UserDefaults.standard
        // Off unless a test asks for it, though the app's switch starts on:
        // most of this suite scripts a recorder that stays where it is while
        // the clock is moved, which is a stop to Auto-Pause, and each of
        // those tests is about what a recording does when nothing pauses it.
        // `HikeRecorderTests+AutoPause.swift` is the half with it on.
        defaults.set(autoPause, forKey: SettingsSwitch.autoPause.key)
        configureDefaults(defaults)
        let instance = HikeRecorder(
            container: container,
            saveModelContext: saveModelContext,
            photoStore: photoStore,
            source: source,
            elevationSource: elevationSource,
            motionSource: motionSource,
            trailGraphProvider: trailGraphProvider,
            trailGraphRetryPolicy: trailGraphRetryPolicy,
            trailGraphRetryJitter: trailGraphRetryJitter,
            trailGraphNetworkDecision: trailGraphNetworkDecision,
            defaults: defaults,
            powerMonitor: powerMonitor
                // Never the default one in a test: it registers for
                // process-wide notifications, and a suite that ran on a laptop
                // in Low Power Mode would otherwise assert against the
                // machine's battery rather than against the policy.
                ?? PowerStateMonitor(
                    read: { PowerState() },
                    observesNotifications: false
                ),
            sharedStateStore: sharedStateStore,
            liveActivityController: liveActivityController,
            movementReminders: movementReminders,
            placeNames: placeNames,
            journalDirectory: directory,
            openJournalHandle: openJournalHandle,
            clock: clock.read,
            journalFlushDelay: .zero,
            autoPauseEvidence: autoPauseEvidence,
            automaticallyRecovers: automaticallyRecovers
        )
        recorder = instance
        return instance
    }

    func matchedPathGraph() -> TrailGraph {
        straightPathGraph(named: "Matched Path", id: 201)
    }

    func liveMatchingGraph() -> TrailGraph {
        straightPathGraph(named: "Live Path", id: 101)
    }

    /// One way of one segment, about 7.5 m west of where the recordings here
    /// walk. `id` is the way's, and its first point's.
    private func straightPathGraph(named name: String, id: Int64) -> TrailGraph {
        TrailGraph(
            points: [id: (47.6298, 12.8599), id + 1: (47.6305, 12.8599)],
            ways: [FixtureWay(id: id, through: [id, id + 1], name: name)]
        )
    }

    func ambiguityGraph() -> TrailGraph { .fork }

    func fix(
        latitude: Double,
        longitude: Double = 12.86,
        accuracy: CLLocationAccuracy = 8,
        speed: CLLocationSpeed = 1
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(
                latitude: latitude,
                longitude: longitude
            ),
            altitude: 600,
            horizontalAccuracy: accuracy,
            verticalAccuracy: 5,
            course: 0,
            speed: speed,
            timestamp: clock.now
        )
    }

    func acceleratedLocations(
        from track: GPXImport.Track,
        endingAt endDate: Date,
        duration: TimeInterval = 20
    ) -> [CLLocation] {
        guard track.route.count > 1 else { return [] }
        let interval = duration / Double(track.route.count - 1)
        let startedAt = endDate.addingTimeInterval(-duration)

        return track.route.enumerated().map { index, point in
            let speed: CLLocationSpeed
            if index == 0 {
                speed = 0
            } else {
                speed = RouteGeometry.distanceMeters(
                    from: track.route[index - 1].clCoordinate,
                    to: point.clCoordinate
                ) / interval
            }
            return CLLocation(
                coordinate: point.clCoordinate,
                altitude: point.elevation ?? 0,
                horizontalAccuracy: 5,
                verticalAccuracy: point.elevation == nil ? -1 : 5,
                course: 0,
                speed: speed,
                timestamp: startedAt.addingTimeInterval(
                    Double(index) * interval
                )
            )
        }
    }

}
