//
//  WatchRecorder.swift
//  OpenHikesWatch
//
//  Recording a hike on the watch, with no phone involved. The phone is never
//  told that one is in progress: see ``WatchRecordedWalk``.
//
//  The workout session is there to keep the app alive. watchOS suspends an
//  ordinary app within seconds of the wrist dropping; an `HKWorkoutSession`
//  with `workout-processing` in `WKBackgroundModes` is what keeps this process
//  running and its fixes arriving, so it starts before the first fix is asked
//  for and ends after the last one is kept.
//
//  Its builder is always discarded, never finished, on every path out of a
//  recording. The phone's `HealthKitWorkoutWriter` is the walk's only Health
//  writer, and a finished builder would put a second workout there for the same
//  walk. The session is read for heart rate alone: see
//  ``WatchWorkoutCollection``.
//
//  The walk is in memory until Stop, so every kept fix, pause and resume is
//  also appended to a journal on disk (``WatchRecordingJournalBuffer``). The
//  time a process was gone is a pause and not a leg, because nothing observed
//  it.
//

import CoreLocation
import Foundation
import HealthKit
import Observation
import OpenHikesShared
import os

@MainActor
@Observable
final class WatchRecorder: NSObject {
    nonisolated static let logger = Logger(subsystem: "OpenHikesWatch", category: "Recorder")

    /// Where a recording is.
    enum Phase: Equatable {
        case idle
        /// Asking for location and Health permission, for as long as the hiker
        /// takes to answer. Nothing is timed yet: see ``WatchRecordingClock``.
        case preparing
        case recording
        case paused
        /// Stopped, and the walk is being written to the disk queue, off the
        /// main actor. It is called kept only once it has landed.
        case saving
        /// Reading the journal the last process left, at launch and each time
        /// an unreadable one is asked for again. Start and the queue's drain
        /// wait on it. Not ``saving``: leaving that for `.idle` plays the
        /// haptic of a save.
        case checkingJournal
        /// Stopped, and the walk is on disk waiting for the phone.
        case saved(WatchRecordedWalk)
        /// Stopped, and the walk could not be written. This is the only copy of
        /// it, so nothing starts over it until ``retrySave()`` writes it or
        /// ``discardUnsaved()`` throws it away.
        case unsaved(WatchRecordedWalk)
        /// A recording the last process never finished, waiting for the hiker
        /// to say what becomes of it.
        ///
        /// `continueRefusal` is why the last Continue could not start. It is in
        /// the phase so that leaving the phase drops it.
        case interrupted(WatchRecoveredRecording, continueRefusal: String? = nil)
        /// A journal that could not be read. It may be the only copy of a walk,
        /// so Start waits until it reads or the hiker throws it away.
        case unreadableJournal
        /// Shown to the hiker as it is, so each site words it with
        /// `String(localized:)`: a bare literal here never reaches the String
        /// Catalog.
        case failed(String)

        var isActive: Bool {
            switch self {
            case .recording, .paused: true
            case .idle, .preparing, .saving, .checkingJournal, .saved, .unsaved, .interrupted, .unreadableJournal,
                .failed: false
            }
        }

        /// Whether Start may begin a recording from here.
        var canStart: Bool {
            switch self {
            case .idle, .saved, .failed: true
            // `.preparing` waits on a permission prompt, and a second tap
            // before it is answered would start a second `HKWorkoutSession` and
            // leak the first. The others would reset the accumulator, or start
            // a journal, over what may be the only copy of a walk.
            case .preparing, .recording, .paused, .saving, .checkingJournal, .unsaved, .interrupted,
                .unreadableJournal: false
            }
        }
    }

    /// Set only by this type, across its files.
    var phase: Phase = .checkingJournal {
        didSet {
            // Here rather than beside each way out of a hold, so no change of
            // phase can leave a walk waiting for a drain nothing runs.
            if oldValue.queueHold(recording: sessionID).releases(into: queueHold) { onQueueReleased?() }
        }
    }

    /// Whether the hiker has refused this watch location outright. A recording
    /// fails with the reason; following a trail has no such moment, so the map
    /// says it while this is true.
    private(set) var isLocationRefused = false
    /// Whether the pause in force is one Auto-Pause made, which ends by itself
    /// when the hiker walks on. It changes only with a pause, so the recording
    /// screen may read it.
    var isAutoPaused = false
    /// The live figures, which the root never reads.
    let stats = WatchRecordingStats()

    /// Called once per accepted fix, so a trail being followed is advanced from
    /// this feed rather than by a second `CLLocationManager`.
    var onFix: (@MainActor (CLLocation) -> Void)?

    /// Called once whenever a recording ends with a walk it wrote to the disk
    /// queue, with the queue as the write left it.
    ///
    /// A callback and not only what ``stop()`` returns, because a workout
    /// session that fails ends a recording too, and its walk has to be offered
    /// to the phone the same way.
    var onWalkQueued: (@MainActor (WatchRecordedWalk, WatchQueuedWalks) -> Void)?

    /// Called once whenever a recording ends and has taken the location
    /// receiver down with it, whatever ended it: a map still open under the
    /// recording may need the receiver back, and only the model knows.
    ///
    /// Told whether the recording was paused when it ended. Nothing reaches
    /// ``onFix`` during a pause, so the last fix it passed on is where the
    /// hiker paused.
    var onRecordingEnded: (@MainActor (_ whilePaused: Bool) -> Void)?

    /// Called when Auto-Pause's own pause ends by itself, before the walk away
    /// reaches ``onFix``: a trail being followed has to hear it as it hears a
    /// Resume.
    var onAutoResume: (@MainActor () -> Void)?

    /// Called when a change of phase lets go of a queued walk ``queueHold``
    /// kept back, so the drain that skipped it runs again.
    var onQueueReleased: (@MainActor () -> Void)?

    @ObservationIgnored private let store: WatchStore
    @ObservationIgnored private let glances = WatchGlancePublisher()
    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private let locations = CLLocationManager()
    /// The session and builder this recording holds, the only ones whose
    /// callbacks speak for it.
    @ObservationIgnored var workout = WatchWorkoutOwnership<HKWorkoutSession, HKLiveWorkoutBuilder>()
    @ObservationIgnored var accumulator = WatchWalkAccumulator()
    /// Set before the phase that is about it, so ``queueHold`` never names
    /// another session while the recorder waits on anything.
    @ObservationIgnored private var sessionID = UUID()
    /// Set with ``window`` once the prompts are answered.
    @ObservationIgnored private var startedAt = Date.now
    /// Refuses fixes taken before this recording, or its current leg, began.
    @ObservationIgnored var window = RecordingFixWindow(opensAt: .now)
    /// The trail this recording was started along, if any. Kept after it ends,
    /// so read it with ``phase``.
    @ObservationIgnored private(set) var trailHikeID: UUID?
    @ObservationIgnored var autoPause = WatchAutoPause<CLLocation>()
    /// Rings at ``WatchAutoPause/decisionDate``, so a stop no fix arrives
    /// during is still called.
    @ObservationIgnored var autoPauseTimer: Task<Void, Never>?
    @ObservationIgnored private var trailTitle: String?
    @ObservationIgnored private var journal: WatchRecordingJournalWriter
    /// The start waiting for the hiker to answer the location prompt, resumed
    /// by ``authorizationSettled(as:)`` alone.
    @ObservationIgnored private var authorizationWaiter: CheckedContinuation<CLAuthorizationStatus, Never>?

    init(store: WatchStore) {
        self.store = store
        journal = WatchRecordingJournalWriter(file: store.recordingJournal)
        super.init()
        // On the main actor, so that every delivery below takes `onMainActor`'s
        // synchronous path: see WatchMainActorDelivery.swift.
        locations.delegate = self
        locations.desiredAccuracy = kCLLocationAccuracyBest
        locations.distanceFilter = WatchFixPolicy.minimumDisplacement
        locations.allowsBackgroundLocationUpdates = true
        // Not synchronously: replaying a long journal would hold the first
        // frame. The phase holds Start back until it answers.
        Task { await self.checkJournal() }
        // A complication still showing the last process's recording shows a
        // walk that ended with it. If HealthKit hands the session back,
        // resuming says so again.
        publishGlance()
    }

    /// Starts a recording, optionally naming the trail being walked.
    func start(trailHikeID: UUID? = nil, title: String? = nil) async {
        guard phase.canStart else { return }
        sessionID = UUID()
        phase = .preparing
        self.trailHikeID = trailHikeID
        trailTitle = title
        accumulator = WatchWalkAccumulator()
        resetAutoPause()
        stats.reset()

        // Read once the prompts are answered, so that the walk, the window and
        // the workout all start then and none of them counts the wait.
        var refusal: String?
        let clock = await WatchRecordingClock.starting {
            refusal = await requestPermissions()
            return refusal == nil
        }
        if let clock {
            startedAt = clock.startedAt
            window = clock.window
            refusal = startWorkoutSession(at: clock.startedAt)
        }
        if let refusal {
            phase = .failed(refusal)
            return
        }
        beginJournal()
        locations.startUpdatingLocation()
        phase = .recording
        publishGlance()
    }

    func pause() {
        // Before the phase is read: when a stop is called between the screen
        // drawing Pause and the tap landing, the tap makes that pause the
        // hiker's.
        guard !takeOverAutoPause(), phase == .recording else { return }
        resetAutoPause()
        accumulator.pause()
        journaling { try $0.record(.paused(.now), at: .now) }
        workout.session?.pause()
        // The feed keeps running. A paused session with no location updates
        // would leave the system free to suspend this app for good.
        phase = .paused
        publishGlance()
    }

    /// Resumes at once, whoever paused.
    func resume() {
        guard phase == .paused else { return }
        resetAutoPause()
        workout.session?.resume()
        let now = Date.now
        window.reopen(at: now)
        journaling { try $0.record(.resumed(now), at: now) }
        phase = .recording
        publishGlance()
    }

    /// Stops, writes the walk to disk and hands it back for sending.
    ///
    /// Returns `nil` for a recording too short to keep, and for a walk the disk
    /// refused, which stays in hand as ``Phase/unsaved(_:)``.
    @discardableResult func stop() async -> WatchRecordedWalk? {
        guard phase.isActive else { return nil }
        let wasPaused = phase == .paused
        // Before anything is awaited, so a second Stop finds nothing to stop.
        phase = .saving
        resetAutoPause()
        locations.stopUpdatingLocation()
        endWorkoutSession()
        glances.publish(.idle(at: .now))
        // Now rather than once the walk is written, so a trail screen still
        // asking gets the receiver back without waiting for the disk.
        onRecordingEnded?(wasPaused)

        let walk = accumulator.recordedWalk(
            sessionID: sessionID,
            startedAt: startedAt,
            endedAt: .now,
            trailHikeID: trailHikeID,
            title: trailTitle
        )
        return await settle(walk)
    }

    /// Clears a finished or failed recording once the hiker has seen it. Never
    /// an unsaved, interrupted or unreadable one: each may be the only copy of
    /// a walk, and has its own Save and Discard.
    func acknowledge() {
        switch phase {
        case .saved, .failed: phase = .idle
        case .idle, .preparing, .recording, .paused, .saving, .checkingJournal, .unsaved, .interrupted,
            .unreadableJournal: break
        }
    }

    // MARK: Permissions

    /// Asks for what a recording needs, and answers why it cannot begin, or
    /// `nil` when it can. The caller decides the phase: `.failed` for a Start,
    /// and never for a Continue, whose walk is still only in the journal.
    private func requestPermissions() async -> String? {
        switch await locationAuthorization() {
        case .authorizedWhenInUse, .authorizedAlways:
            break
        case .denied, .restricted, .notDetermined:
            // Without this the recording would run with no fix ever delivered.
            return String(localized: "OpenHikes needs location access to record a hike.")
        @unknown default:
            break
        }

        guard HKHealthStore.isHealthDataAvailable() else {
            return String(localized: "This watch can’t start a workout, so a recording couldn’t stay running.")
        }
        do {
            // Share is what a session needs, though no workout is saved.
            try await healthStore.requestAuthorization(
                toShare: [HKQuantityType.workoutType()],
                read: [HKQuantityType(.heartRate)]
            )
            return nil
        } catch {
            Self.logger.error("Health authorization failed: \(error.localizedDescription, privacy: .public)")
            return String(localized: """
                OpenHikes needs permission to start a workout, \
                which is what keeps a recording running.
                """)
        }
    }

    /// The hiker's answer to the location prompt, asked for if need be.
    /// `requestWhenInUseAuthorization()` returns at once and says nothing about
    /// the choice, which arrives at the delegate, so this waits for it.
    private func locationAuthorization() async -> CLAuthorizationStatus {
        let status = locations.authorizationStatus
        guard status == .notDetermined else { return status }
        locations.requestWhenInUseAuthorization()
        return await withCheckedContinuation { continuation in
            let settled = locations.authorizationStatus
            if settled == .notDetermined {
                authorizationWaiter = continuation
            } else {
                continuation.resume(returning: settled)
            }
        }
    }

    /// Lets a waiting start go, once there is something to tell it.
    func authorizationSettled(as status: CLAuthorizationStatus) {
        // Outside the waiter's guard: a hiker following a trail who grants
        // access in Settings has no start waiting.
        isLocationRefused = Self.isRefused(status)
        guard status != .notDetermined, let waiter = authorizationWaiter else { return }
        authorizationWaiter = nil
        waiter.resume(returning: status)
    }

    // MARK: The workout session

    /// Starts a session whose activity begins at `startDate`: a new recording's
    /// own start, or now for one carried on. Answers why it could not, or `nil`
    /// once it has.
    private func startWorkoutSession(at startDate: Date = .now) -> String? {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .hiking
        configuration.locationType = .outdoor
        do {
            let started = try HKWorkoutSession(
                healthStore: healthStore,
                configuration: configuration
            )
            attach(started)
            started.startActivity(with: startDate)
            started.associatedWorkoutBuilder().beginCollection(withStart: startDate) { _, error in
                if let error {
                    Self.logger.error(
                        "Workout collection did not begin: \(error.localizedDescription, privacy: .public)"
                    )
                }
            }
            return nil
        } catch {
            Self.logger.error("Workout session failed to start: \(error.localizedDescription, privacy: .public)")
            return String(localized: """
                A workout couldn’t be started, \
                so a recording wouldn’t survive the screen going dark.
                """)
        }
    }

    /// Makes a session this recorder's, whether it was just started or handed
    /// back by HealthKit after a crash. The data source is set on a recovered
    /// builder too, because a recovered session does not bring the last one
    /// back.
    private func attach(_ attached: HKWorkoutSession) {
        let collector = attached.associatedWorkoutBuilder()
        collector.dataSource = heartRateSource(for: attached.workoutConfiguration)
        collector.delegate = self
        attached.delegate = self
        workout.attach(attached, builder: collector)
    }

    /// Ends the session and throws the builder's workout away: see this file's
    /// header.
    ///
    /// Let go of before it is ended: an ended session can still report a
    /// failure, and its builder a reading, once the next recording has begun.
    private func endWorkoutSession() {
        guard let ended = workout.release() else { return }
        ended.session.end()
        ended.builder.discardWorkout()
    }

    /// Stops the recording `failed` was holding up, if it still is: asked again
    /// here because the hiker may have stopped it and started another since the
    /// callback. ``stop()`` leaves the active phase before it first suspends,
    /// so nothing comes between this answer and that.
    func stop(afterFailureOf failed: HKWorkoutSession) async {
        guard workout.failureEnds(failed, isRecording: phase.isActive) else { return }
        await stop()
    }

    // MARK: Fixes

    func received(_ location: CLLocation) {
        // The window before anything else reads the fix: a cached one from
        // before Start would otherwise be the first kept, and the gap to the
        // next would count as walking.
        guard phase == .recording, window.admits(location.timestamp) else { return }
        // Every fix, kept for the track or not: one too loose or too close to
        // keep is still evidence of a place being stayed at.
        if let stoppedAt = autoPause.observe(AutoPauseWatch.Fix(location)) {
            beginAutoPause(since: stoppedAt)
            return
        }
        scheduleAutoPauseCheck()
        // A height too uncertain to climb on is dropped on its own, and the
        // position still offered.
        let elevation = AltitudePolicy.trustedAltitude(
            location.altitude,
            verticalAccuracy: location.verticalAccuracy
        )
        let kept = accumulator.accept(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            timestamp: location.timestamp,
            horizontalAccuracy: location.horizontalAccuracy,
            elevationMeters: elevation
        )
        guard kept, let fix = accumulator.lastFix else { return }
        journaling { try $0.record(.fix(fix), at: location.timestamp) }
        stats.update(from: snapshot)
        publishGlance(asOf: location.timestamp)
        onFix?(location)
    }

    var snapshot: WatchWalkAccumulatorSnapshot {
        WatchWalkAccumulatorSnapshot(
            distanceMeters: accumulator.distanceMeters,
            activeSeconds: accumulator.activeSeconds,
            elevationGainMeters: accumulator.reportedElevationGainMeters,
            averageSpeedMetersPerSecond: accumulator.averageSpeedMetersPerSecond,
            fixCount: accumulator.fixes.count
        )
    }

    /// Tells the complication the phase and the figures as they stand; the
    /// publisher decides which are worth a write.
    ///
    /// `asOf` is a fix's own timestamp, because
    /// ``WatchWalkAccumulator/activeSeconds`` runs to the last kept fix and a
    /// batch can be delivered late.
    func publishGlance(asOf date: Date = .now) {
        let state: WatchGlance.State = switch phase {
        case .recording: .recording
        case .paused: .paused
        case .idle, .preparing, .saving, .checkingJournal, .saved, .unsaved, .interrupted, .unreadableJournal,
            .failed: .idle
        }
        glances.publish(
            WatchGlance(
                state: state,
                distanceMeters: accumulator.distanceMeters,
                activeSeconds: accumulator.activeSeconds,
                updatedAt: date
            )
        )
    }

    /// Fixes arriving while nothing is being recorded, for a trail followed
    /// without a recording.
    func receivedWhileIdle(_ location: CLLocation) {
        guard !phase.isActive else { return }
        onFix?(location)
    }

    /// Starts the location feed without a recording, for following a trail.
    /// There is no workout session, so it lasts only while the app is on
    /// screen.
    func startFollowingFeed() {
        guard !phase.isActive else { return }
        let status = locations.authorizationStatus
        isLocationRefused = Self.isRefused(status)
        if status == .notDetermined {
            locations.requestWhenInUseAuthorization()
        }
        // Started even on a refusal: it costs nothing then, and makes the feed
        // live the moment a grant arrives from Settings.
        locations.startUpdatingLocation()
    }

    private static func isRefused(_ status: CLAuthorizationStatus) -> Bool {
        status == .denied || status == .restricted
    }

    func stopFollowingFeed() {
        guard !phase.isActive else { return }
        locations.stopUpdatingLocation()
    }
}

// In an extension of the same file: it can reach the recorder's private state,
// and the class body stays within the lint's type length.
extension WatchRecorder {
    // MARK: The queue

    var queueHold: WatchQueueHold { phase.queueHold(recording: sessionID) }

    // MARK: Keeping a stopped walk

    /// Writes an unsaved walk again, and offers it to the phone once it is on
    /// disk. The same session ID, so the phone is sent one walk however often
    /// this is pressed.
    @discardableResult func retrySave() async -> WatchRecordedWalk? {
        guard case .unsaved(let walk) = phase else { return nil }
        sessionID = walk.sessionID
        phase = .saving
        return await settle(walk)
    }

    /// Throws away a walk that could not be written, which only the hiker
    /// decides. The walk stays until its journal is gone, or the next launch
    /// would offer it back. Answers whether it went.
    @discardableResult func discardUnsaved() -> Bool {
        guard case .unsaved = phase, closeJournal() else { return false }
        phase = .idle
        return true
    }

    /// Puts a stopped walk on the disk queue, and leaves the phase and the
    /// journal as that went. On disk before anything is told it exists, so
    /// ``onWalkQueued`` is never called for an unsaved walk.
    private func settle(_ walk: WatchRecordedWalk?) async -> WatchRecordedWalk? {
        var queued: WatchQueuedWalks?
        let stopped = await WatchStoppedWalk.settle(walk) { walk in
            queued = await self.store.walks.enqueue(walk)
            return queued != nil
        }
        switch stopped {
        case .tooShort:
            closeJournal()
            phase = .failed(String(localized: "That hike was too short to keep."))
            return nil
        case .unsaved(let walk):
            // The journal stays, with everything waiting written out: it is now
            // the walk's only copy on disk.
            journaling { try $0.flush() }
            phase = .unsaved(walk)
            return nil
        case .saved(let walk):
            // After the enqueue, never before. A process killed between the two
            // leaves both, which ``WatchRecordingRecovery`` recognizes; the
            // other order would leave neither.
            closeJournal()
            phase = .saved(walk)
            if let queued { onWalkQueued?(walk, queued) }
            return walk
        }
    }

    // MARK: An interrupted recording

    /// Reads the journal the last process left, off the main actor, and offers
    /// its walk or lets Start go.
    private func checkJournal() async {
        let recovery = await WatchRecordingRecovery.checking(journal.file, against: store.walks)
        // Only a seeded launch leaves `.checkingJournal` by another way, and
        // its phase stands.
        guard phase == .checkingJournal else { return }
        switch recovery {
        case .nothing:
            phase = .idle
        case .alreadyQueued:
            closeJournal()
            phase = .idle
        case .offer(let recovered):
            phase = .interrupted(recovered)
            recoverWorkoutSession()
        case .unreadable:
            phase = .unreadableJournal
        }
    }

    /// Reads an unreadable journal again: whenever the app comes to the front,
    /// and when the hiker asks.
    func checkJournalAgain() {
        guard phase == .unreadableJournal else { return }
        phase = .checkingJournal
        Task { await checkJournal() }
    }

    /// Carries on recording an interrupted walk, under a new workout session
    /// and the same session ID, so that Stop's walk goes over any copy the last
    /// Stop queued.
    func continueInterrupted() async {
        guard case .interrupted(var recovered, _) = phase else { return }
        sessionID = recovered.sessionID
        phase = .preparing
        // That copy can be a batch of fixes ahead of the journal, so the walk
        // carries on from the copy's last fix. Written down too, so a second
        // interruption replays them.
        if let queued = await store.walks.walk(recovered.sessionID), let tail = recovered.tail(in: queued) {
            recovered.carryOn(through: tail)
            for fix in tail {
                journaling { try $0.record(.fix(fix), at: fix.timestamp) }
            }
        }
        if let refusal = await requestPermissions() ?? startWorkoutSession() {
            // Back to the choice: the walk is still only in the journal, and a
            // `.failed` phase would let the next Start write over it.
            phase = .interrupted(recovered, continueRefusal: refusal)
            return
        }
        resume(recovered, paused: false)
    }

    /// Keeps an interrupted walk as it stood.
    ///
    /// The copy the last Stop queued is kept when it holds every fix the
    /// journal does, because the journal may lack its last ones. Letting go of
    /// its hold runs the drain that sends it, so ``onWalkQueued`` is not called
    /// for it. Otherwise the journal's walk is written over it.
    func saveInterrupted() async {
        guard case .interrupted(let recovered, _) = phase else { return }
        sessionID = recovered.sessionID
        phase = .saving
        if let queued = await store.walks.walk(recovered.sessionID), recovered.tail(in: queued) != nil {
            closeJournal()
            phase = .saved(queued)
            return
        }
        _ = await settle(recovered.finishedWalk())
    }

    /// Throws an interrupted walk or an unreadable journal away, which only the
    /// hiker decides. Answers whether it went.
    ///
    /// Only once the journal is gone: the disk can refuse the removal, and a
    /// later launch that could read what is left would offer the discarded walk
    /// again. So the choice stays on screen until a Discard takes.
    @discardableResult func discardInterrupted() -> Bool {
        switch phase {
        case .interrupted, .unreadableJournal:
            guard closeJournal() else {
                // The refused Discard is the news now.
                if case .interrupted(let recovered, _?) = phase { phase = .interrupted(recovered) }
                return false
            }
            phase = .idle
            return true
        case .idle, .preparing, .recording, .paused, .saving, .checkingJournal, .saved, .unsaved, .failed:
            return false
        }
    }

    /// Asks HealthKit for the workout session the last process was running. At
    /// every launch that finds a journal, rather than from
    /// `WKApplicationDelegate.handleActiveWorkoutRecovery()`, which would need
    /// an app delegate to reach this object before the scene exists.
    private func recoverWorkoutSession() {
        Task { [weak self, healthStore] in
            do {
                let recovered = try await healthStore.recoverActiveWorkoutSession()
                self?.adopt(recovered)
            } catch {
                Self.logger.error("Workout recovery failed: \(error.localizedDescription, privacy: .public)")
                self?.adopt(nil)
            }
        }
    }

    /// Carries on under the session HealthKit handed back, or leaves the choice
    /// with the hiker when there was none.
    private func adopt(_ recoveredSession: HKWorkoutSession?) {
        guard case .interrupted(let recovered, _) = phase else {
            // The hiker answered first, and a session nothing records into
            // would only hold the app awake.
            recoveredSession?.end()
            recoveredSession?.associatedWorkoutBuilder().discardWorkout()
            return
        }
        guard let recoveredSession else {
            // A walk Stop would have refused as too short is not offered.
            if recovered.finishedWalk() == nil { discardInterrupted() }
            return
        }
        attach(recoveredSession)
        resume(recovered, paused: recovered.wasPaused)
    }

    /// Puts an interrupted recording back on the recorder and the feed.
    private func resume(_ recovered: WatchRecoveredRecording, paused: Bool) {
        let now = Date.now
        // The start the recording already had, and a window opened at the
        // break: what the feed still holds from before it is ground nobody
        // observed. A recovery that stays paused reopens it at ``resume()``.
        let clock = WatchRecordingClock(continuing: recovered.header, at: now)
        sessionID = recovered.sessionID
        startedAt = clock.startedAt
        trailHikeID = recovered.header.trailHikeID
        trailTitle = recovered.header.title
        accumulator = recovered.accumulator
        resetAutoPause()
        // Auto-Pause's own pause stays the app's under the session HealthKit
        // handed back: see ``WatchAutoPause``. Continue is the hiker's own
        // answer, and passes `paused` as false.
        let autoPaused = paused && recovered.wasAutoPaused && autoPause.isEnabled
        // The outage is a pause, so the next fix opens a new leg. Written down
        // too, so a second interruption replays the same break.
        accumulator.pause()
        window = clock.window
        journaling { journal in
            // As the app's, so that a second relaunch takes it up too. It takes
            // nothing back: no fix is kept after `now`.
            if autoPaused {
                try journal.record(.autoPaused(now), at: now)
            } else if paused {
                try journal.record(.paused(now), at: now)
            } else {
                try journal.record(.paused(now), .resumed(now), at: now)
            }
        }
        stats.reset()
        stats.update(from: snapshot)
        locations.startUpdatingLocation()
        phase = paused ? .paused : .recording
        if autoPaused {
            autoPause.resumePause()
            isAutoPaused = true
        }
        publishGlance()
    }

    // MARK: The journal

    /// Lets the journal go, and answers whether it is gone. Only a Discard
    /// waits on the answer: a journal left beside a queued walk, or one too
    /// short to keep, is let go at the next launch.
    @discardableResult private func closeJournal() -> Bool {
        do {
            try journal.close()
            return true
        } catch {
            Self.logger.error("Recording journal not removed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func beginJournal() {
        let header = WatchRecordingJournalHeader(
            sessionID: sessionID,
            startedAt: startedAt,
            trailHikeID: trailHikeID,
            title: trailTitle
        )
        journaling { try $0.begin(header) }
    }

    /// Writes to the journal, and logs a failure rather than stop: see
    /// ``WatchRecordingJournalWriter``.
    func journaling(_ write: (inout WatchRecordingJournalWriter) throws -> Void) {
        do {
            try write(&journal)
        } catch {
            Self.logger.error("Recording journal not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: The data source

    /// A live data source that goes on collecting heart rate, as HealthKit set
    /// it up, and stops everything else: see ``WatchWorkoutCollection``.
    private func heartRateSource(for configuration: HKWorkoutConfiguration) -> HKLiveWorkoutDataSource {
        let source = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
        let defaults = source.typesToCollect
        let collection = WatchWorkoutCollection(defaults: Set(defaults.map(\.identifier)))
        for type in defaults where collection.stopped.contains(type.identifier) {
            source.disableCollection(for: type)
        }
        // So a recording on a real watch shows whether the change took.
        let left = source.typesToCollect.map(\.identifier).sorted().joined(separator: ", ")
        let stopped = collection.stopped.sorted().joined(separator: ", ")
        Self.logger.notice("Workout collects \(left, privacy: .public); stopped \(stopped, privacy: .public)")
        return source
    }
}
