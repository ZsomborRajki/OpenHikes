//
//  HikeRecorder.swift
//  OpenHikes
//
//  App-scoped live recording coordinator. The view may come and go; this
//  object owns Core Location delivery, the crash-safe journal, and the
//  persisted draft Hike, finalized in place by Stop.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

@Observable
final class HikeRecorder: NSObject {
    nonisolated static let logger = Logger(
        subsystem: "OpenHikes",
        category: "HikeRecorder"
    )

    enum Phase: Equatable {
        case idle
        case recovering
        case waitingForFix
        case recording
        case paused
        case saving
        /// An interrupted recording that could not be read back, which nothing
        /// starts over: see `HikeRecorder+UnreadableJournal.swift`.
        ///
        /// `discardRefused` is whether the disk refused the last Discard, in
        /// the phase so that leaving the phase drops it.
        case unreadableJournal(discardRefused: Bool = false)
        case failed(RecordingFailure)
    }

    enum RecoveryState: Equatable {
        case absent
        case resumed
        case needsDecision(RecordingRecoverySummary)
    }

    /// ``powerStateObservation`` is the one task that lives as long as the
    /// recorder instead of a session, so only this ends it.
    nonisolated deinit { powerStateObservation?.cancel() }

    var phase: Phase = .idle
    var recoveryState: RecoveryState = .absent
    var sessionStartedAt: Date?
    /// How many recordings this launch has begun. One it recovered had begun
    /// before.
    var sessionsBegun = 0
    var currentHike: Hike?

    let stats = RecordingStats()
    let trace = RecordingTrace()

    @ObservationIgnored let container: ModelContainer
    @ObservationIgnored let saveModelContext: (ModelContext) throws -> Void
    /// Where a discarded draft's photo files are erased from, so that a suite
    /// never writes in the host app's photo directory.
    @ObservationIgnored let photoStore: HikePhotoStore
    /// False for a launch on the in-memory fallback: see
    /// ``OpenHikesModel/storageIsDurable`` and
    /// `HikeRecorder+TemporaryStorage.swift`.
    @ObservationIgnored let storageIsDurable: Bool
    /// The finished walk whose journal this launch keeps, because it saved the
    /// hike in memory alone. Never set where the storage is durable.
    @ObservationIgnored var keptForNextLaunch: UUID?
    @ObservationIgnored let source: any RecordingLocationSource
    @ObservationIgnored let elevationSource: (any RecordingElevationSource)?
    @ObservationIgnored let motionSource: (any RecordingMotionSource)?
    @ObservationIgnored let trailGraphProvider: (any TrailGraphProviding)?
    @ObservationIgnored let trailGraphRetryPolicy: TrailGraphPrefetchRetryPolicy
    @ObservationIgnored let trailGraphRetryJitter: @Sendable () -> Double
    @ObservationIgnored let distanceEvidenceSource: (any RecordingDistanceEvidenceSource)?
    /// Whether the radio may be used for a trail graph, and why not when it
    /// may not. The composition root answers from ``TileCache``; a recorder
    /// built without one allows it.
    @ObservationIgnored let trailGraphNetworkDecision:
        @Sendable (TileFetchPurpose) -> TileNetworkDecision
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let sharedStateStore: (any RecordingSharedStateStoring)?
    /// The Lock Screen and Dynamic Island. `nil` draws no activity, which is
    /// what a suite wants.
    @ObservationIgnored let liveActivityController: HikeLiveActivityController?
    /// Where a finished hike goes if the hiker asked for it in Health, or
    /// `nil` for a launch that must not reach HealthKit — see
    /// ``OpenHikesModel/makeWorkoutWriter()``.
    @ObservationIgnored let workoutWriter: (any HikeWorkoutWriting)?
    /// One operation at a time for each hike, shared with every other path
    /// into Health: see ``HikeWorkoutQueue``.
    @ObservationIgnored let workoutQueue = HikeWorkoutQueue()
    /// What the weather badge holds, read once when a finished hike is written
    /// to Health.
    @ObservationIgnored let weatherState: () -> WeatherBadgeState
    /// The reminders a pause can produce, `nil` for none. The same instance
    /// the walk session holds: see ``MovementReminderController``.
    @ObservationIgnored let movementReminders: MovementReminderController?
    /// What the town a recording started in is called, or `nil` for a launch
    /// that must not ask — see ``RecordingPlaceNaming``, and
    /// ``nameStartPlace(at:)`` for when it is asked.
    @ObservationIgnored let placeNames: (any RecordingPlaceNaming)?
    /// Told the id of every recording once it is saved, so that the walk
    /// session does not start a walk along the line just finished: see
    /// ``TrailWalkSession/recordingDidSave(hikeID:)``. The composition root
    /// sets it, because the session is built after this.
    @ObservationIgnored var recordingDidSave: ((UUID) -> Void)?
    /// What a Stop the launch's recovery saves waits for, at most
    /// ``downloadsOpeningBudget``, before it reads its trail graph: the
    /// downloaded areas. Recovery starts ahead of their opening, and a lost
    /// stretch read before it would be saved straight across ground the hiker
    /// downloaded. The composition root sets it, because the areas are built
    /// after this.
    @ObservationIgnored var downloadsOpened: (() async -> Void)?
    @ObservationIgnored let journal: TrackJournal?
    /// Why part of the walk is in memory alone, or `nil` while the journal has
    /// all of it on disk: see `HikeRecorder+JournalWrites.swift`.
    var journalWriteFailure: TrackJournalWriteFailure?
    @ObservationIgnored let powerMonitor: PowerStateMonitor
    /// The profile a recording last asked of the source, which outlives the
    /// feed it was for. The recording screen reads ``energyNotice``.
    var energyProfile: RecordingEnergyProfile = .precise
    @ObservationIgnored let clock: @Sendable () -> Date
    /// The seconds a recording's clock is read off: they count on while the
    /// phone sleeps, as it may all through a pause, and a change of the date
    /// does not move them.
    @ObservationIgnored let uptime: @Sendable () -> TimeInterval
    @ObservationIgnored let journalRetryDelay: Duration
    @ObservationIgnored var sessionID: UUID? {
        didSet { releaseStartWaiters() }
    }
    @ObservationIgnored var sessionUptimeBase: TimeInterval?
    @ObservationIgnored var lastAcceptedPoint: RecordingPoint?
    /// The stretch of walk behind ``lastAcceptedPoint``, so that a photo is
    /// placed at its shutter and not at the Use Photo tap. Unobserved, because
    /// it is written on every accepted fix.
    @ObservationIgnored var recentFixes = RecentRecordingFixes()
    /// Whether this pause has had its sensors parked, by
    /// ``parkLocationSensors()`` or, at launch,
    /// ``rearmPausedMovementWatch(at:)``.
    ///
    /// ``stopWatchingPausedRecording()`` leaves a pause not parked yet to the
    /// parking, which asks the controller afresh. Without this both would park
    /// it, and the second would stop a feed the first never started.
    @ObservationIgnored var hasParkedPausedSensors = false
    @ObservationIgnored var accumulator = RecordingDistanceAccumulator()
    @ObservationIgnored var elevationFilter = RecordingElevationFilter()
    @ObservationIgnored var latestMotionState: RecordingMotionState = .unknown
    /// Where this recording has stopped, and whether the pause in force is
    /// the app's own — see `HikeRecorder+AutoPause.swift`.
    @ObservationIgnored var autoPause: RecordingAutoPause
    /// Where every delivered fix and change of motion is written down in a
    /// `DEBUG` build, for settling Auto-Pause's thresholds: see
    /// ``AutoPauseEvidence``.
    @ObservationIgnored let autoPauseEvidence: (@Sendable (AutoPauseEvidence.Record) -> Void)?
    @ObservationIgnored var trailGraphPrefetchStates:
        [TrailGraphRegion: TrailGraphPrefetchState] = [:] {
        // Every region a fix arrived in, and none once the recording ends.
        didSet { trailGraphProvider?.holdForRecording(Set(trailGraphPrefetchStates.keys)) }
    }
    @ObservationIgnored var trailGraphPrefetchTasks: [TrailGraphRegion: Task<Void, Never>] = [:]
    /// The speculative fetch of the regions around the one just loaded. One at
    /// a time, replaced when a new region is entered.
    @ObservationIgnored var neighborPrefetchTask: Task<Void, Never>?
    /// The subscription to ``PowerStateMonitor/state``, held so that `deinit`
    /// can cancel it.
    @ObservationIgnored var powerStateObservation: Task<Void, Never>?
    /// Whether a Start is waiting for its answer. The session it makes clears
    /// it, so it says nothing about a recording under way.
    @ObservationIgnored var startRequested = false {
        didSet { releaseStartWaiters() }
    }
    /// Whoever is waiting for a Start to be answered — see ``settleStart()``.
    @ObservationIgnored var startWaiters: [CheckedContinuation<Void, Never>] = []
    /// Whether the failure in ``phase`` is a refused resume's: see
    /// ``refuseResume(_:)``. Every
    /// ``fail(_:endLocationUpdates:endsActivity:)`` clears it, and the refusal
    /// sets it after its own. Read only through ``isResumeRefused``, which
    /// asks the phase too.
    @ObservationIgnored var failureIsRefusedResume = false
    /// The Start between asking for a session and having one: see
    /// ``activateSessionIfPossible()``. A Discard and ``resetSession()`` clear
    /// it, and a failure clears ``startRequested``; an activation waking from
    /// a suspension checks both to tell whether it is still wanted.
    @ObservationIgnored var activationID: UUID?
    /// The Resume now waiting on the precision sheet or the journal. Stop,
    /// Discard and a newer Resume let go of it, so that the one waiting finds,
    /// when it wakes, that it is no longer wanted.
    @ObservationIgnored var resumeID: UUID?
    /// Whether a ``discard()`` is under way. The phase stays where it was
    /// until its end, so without this a Resume asked for in its waits would
    /// start the GPS behind an idle recorder, and a Pause would mark a journal
    /// already thrown away.
    @ObservationIgnored var isDiscarding = false
    /// What the Start being waited on begins with: see ``RecordingSeed``.
    /// Taken by the activation that makes the session, and let go of by
    /// ``resetSession()``.
    @ObservationIgnored var carriedSeed: RecordingSeed?
    /// The walk a handoff carried when its start failed before a session took
    /// it, kept past the failure for the recording screen's Start to try
    /// again. Let go of by every other start asked for, whether or not it
    /// starts, by any session that starts, and by ``letGoOfUnclaimedWalk()``.
    @ObservationIgnored var unclaimedSeed: RecordingSeed?
    /// Whether the next fix kept opens a new run — see ``RecordingResumeMark``.
    @ObservationIgnored var resumeMark = RecordingResumeMark()
    /// Refuses live fixes taken before this recording, or its current leg,
    /// began — see ``RecordingFixWindow``. `nil` until a session is under way.
    @ObservationIgnored var fixWindow: RecordingFixWindow?
    @ObservationIgnored var acceptedFixRevision: UInt64 = 0
    @ObservationIgnored var liveMatchWindow: [RecordingPoint] = []
    /// How far this walk has gone along each trail the live matcher could
    /// name, for ``suggestedTitle(forDistance:shape:startedAt:)``. Unobserved,
    /// because it is written on every accepted fix.
    @ObservationIgnored var trailNames = RecordingTrailNames()
    /// The town this walk started in, once the geocoder has answered: see
    /// ``nameStartPlace(at:)``.
    @ObservationIgnored var startPlaceName: String?
    /// Whether that town has been asked for, answered or not.
    @ObservationIgnored var hasAskedForStartPlace = false
    /// The app's name for the walk as the stop alert had it, which the save
    /// writes: see ``stop(customName:offeredTitle:)``. Kept here so that a
    /// retried save finds it too.
    @ObservationIgnored var offeredTitle: String?
    /// Whether a tap on Stop is still counting the walk's fixes, so that a
    /// second tap is not a second stop: see ``settledStopStep()``.
    @ObservationIgnored var isSettlingStop = false
    @ObservationIgnored var liveMatchingTask: Task<Void, Never>?
    @ObservationIgnored var liveMatchNeedsRun = false
    @ObservationIgnored var pendingPreparedSave: PendingPreparedSave?
    @ObservationIgnored let journalQueue = SerialAsyncQueue()
    /// The one retry waiting: see ``retryFailedJournalWrite()``.
    @ObservationIgnored var journalRetryTask: Task<Void, Never>?
    @ObservationIgnored var pendingFixMergeTask: Task<Void, Never>?
    /// The recovery pass of a launch that recovers automatically, or the last
    /// ``retryRecovery()``, held so that a caller that switches on ``phase``
    /// can wait for it. `.recovering` is entered at once, whether or not there
    /// is anything to recover, so an App Intent the system launched the process
    /// for would otherwise find a busy recorder. See
    /// ``settleAutomaticRecovery()``.
    @ObservationIgnored var automaticRecoveryTask: Task<Void, Never>?
    @ObservationIgnored let sharedStateQueue = SerialAsyncQueue()
    @ObservationIgnored var lastSharedSnapshotAt: Date?
    /// Whether the widget and the Lock Screen have been told that the session
    /// is over. It stays a few waits longer, and a scene change in one of them
    /// would put the recording back on both, with nothing left to end it.
    @ObservationIgnored var hasClearedSharedState = false

    static let sharedSnapshotInterval: TimeInterval = 15 * 60
    nonisolated static let liveMatchingMaximumPoints = 20
    nonisolated static let liveMatchingDuration: TimeInterval = 60
    /// How long a stop waits for the trail-graph regions its gaps need: a
    /// handful of Overpass queries on a working connection, and not long for a
    /// hiker who finished with no signal.
    nonisolated static let gapGraphDownloadBudget: Duration = .seconds(20)
    /// How long a Stop the launch's recovery saves waits for the downloaded
    /// areas to open (``downloadsOpened``): what opening them takes, with
    /// room.
    nonisolated static let downloadsOpeningBudget: Duration = .seconds(5)

    /// An unreadable journal counts, because it is a recording the hiker has
    /// to decide about: the map says so, and offers no Start and no walk beside
    /// it.
    var isActive: Bool {
        switch phase {
        case .idle: false
        case .recovering, .unreadableJournal: true
        case .waitingForFix, .recording, .paused, .saving, .failed: sessionID != nil || startRequested
        }
    }

    /// Waits out the automatic recovery pass, so that ``phase`` answers about
    /// the hiker's hike and not about the launch. Returns at once when none is
    /// running.
    func settleAutomaticRecovery() async {
        await automaticRecoveryTask?.value
    }

    var canRetrySave: Bool {
        guard case .failed = phase else { return false }
        return pendingPreparedSave != nil
    }

    /// Whether fixes are being taken right now. A paused or failed session is
    /// still `isActive`, which is how the hiker gets back to it.
    var isCapturingFixes: Bool {
        switch phase {
        case .waitingForFix, .recording: true
        case .idle, .recovering, .paused, .saving, .unreadableJournal, .failed: false
        }
    }

    /// How long this session has been running, its pauses and whatever the
    /// phone slept through included, from ``uptime``, so that a clock change
    /// mid-hike cannot make the readout jump. A session recovered from a
    /// journal has lost its uptime baseline, and falls back to the wall clock.
    func elapsedSeconds() -> TimeInterval {
        if let sessionUptimeBase { return max(0, uptime() - sessionUptimeBase) }
        guard let sessionStartedAt else { return 0 }
        return max(0, clock().timeIntervalSince(sessionStartedAt))
    }

    /// Where the journal lives. Falls back to Application Support, because a
    /// missing App Group must not be the difference between recording a hike
    /// and refusing to.
    nonisolated static func journalDirectory(
        appGroupContainer: URL?,
        applicationSupport: URL? = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first
    ) -> URL? {
        (appGroupContainer ?? applicationSupport)?
            .appendingPathComponent("Recording", isDirectory: true)
    }

    init(
        container: ModelContainer,
        saveModelContext: @escaping (ModelContext) throws -> Void = { context in
            try context.save()
        },
        photoStore: HikePhotoStore = .shared,
        source: (any RecordingLocationSource)? = nil,
        elevationSource: (any RecordingElevationSource)? = nil,
        motionSource: (any RecordingMotionSource)? = nil,
        trailGraphProvider: (any TrailGraphProviding)? = nil,
        trailGraphRetryPolicy: TrailGraphPrefetchRetryPolicy = .standard,
        trailGraphRetryJitter: @escaping @Sendable () -> Double = {
            Double.random(in: 0...1)
        },
        distanceEvidenceSource: (any RecordingDistanceEvidenceSource)? = nil,
        trailGraphNetworkDecision: (
            @Sendable (TileFetchPurpose) -> TileNetworkDecision
        )? = nil,
        defaults: UserDefaults = .standard,
        powerMonitor: PowerStateMonitor? = nil,
        sharedStateStore: (any RecordingSharedStateStoring)? = nil,
        liveActivityController: HikeLiveActivityController? = nil,
        movementReminders: MovementReminderController? = nil,
        workoutWriter: (any HikeWorkoutWriting)? = nil,
        weatherState: @escaping () -> WeatherBadgeState = { .idle },
        placeNames: (any RecordingPlaceNaming)? = nil,
        journalDirectory: URL? = nil,
        storageIsDurable: Bool = true,
        openJournalHandle: @escaping @Sendable (URL) throws -> any TrackJournalHandle = { url in
            try FileHandle(forWritingTo: url)
        },
        clock: @escaping @Sendable () -> Date = { Date() },
        uptime: @escaping @Sendable () -> TimeInterval = {
            // `systemUptime` stands still while the phone sleeps, and
            // `CLOCK_MONOTONIC` follows the corrections of the wall clock.
            TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / TimeInterval(NSEC_PER_SEC)
        },
        journalRetryDelay: Duration = .seconds(5),
        autoPausePolicy: AutoPausePolicy = .standard,
        autoPauseEvidence: (@Sendable (AutoPauseEvidence.Record) -> Void)? = nil,
        automaticallyRecovers: Bool = !AppLaunchEnvironment.isRunningTests
    ) {
        let resolvedDirectory = journalDirectory
            ?? Self.journalDirectory(
                appGroupContainer: SharedStore.appGroupContainerURL()
            )
        self.container = container
        self.saveModelContext = saveModelContext
        self.photoStore = photoStore
        self.storageIsDurable = storageIsDurable
        self.source = source ?? SystemRecordingLocationSource()
        self.elevationSource = elevationSource
        self.motionSource = motionSource
        self.trailGraphProvider = trailGraphProvider
        self.trailGraphRetryPolicy = trailGraphRetryPolicy
        self.trailGraphRetryJitter = trailGraphRetryJitter
        self.distanceEvidenceSource = distanceEvidenceSource
        self.trailGraphNetworkDecision = trailGraphNetworkDecision
            ?? { _ in .allowed }
        self.defaults = defaults
        self.powerMonitor = powerMonitor ?? PowerStateMonitor()
        self.sharedStateStore = sharedStateStore
        self.liveActivityController = liveActivityController
        self.movementReminders = movementReminders
        self.workoutWriter = workoutWriter
        self.weatherState = weatherState
        self.placeNames = placeNames
        journal = resolvedDirectory.map { directory in
            TrackJournal(directory: directory, clock: clock, openHandle: openJournalHandle)
        }
        self.clock = clock
        self.uptime = uptime
        self.journalRetryDelay = journalRetryDelay
        autoPause = RecordingAutoPause(watch: AutoPauseWatch(policy: autoPausePolicy))
        self.autoPauseEvidence = autoPauseEvidence
        super.init()
        self.source.sourceDelegate = self
        // The controller sees the hiker's switch move; only the recorder can
        // stop the feed a pause started for it.
        movementReminders?.watchingDidEnd = { [weak self] in
            self?.stopWatchingPausedRecording()
        }
        observePowerState()
        if automaticallyRecovers, journal != nil {
            phase = .recovering
            automaticRecoveryTask = Task { [weak self] in
                await self?.recoverOpenSession()
            }
        }
    }
}

// MARK: - Public API

extension HikeRecorder {
    /// Starts a recording that begins with `seed`, or an ordinary one when
    /// there is nothing to carry. The seed waits on the recorder through the
    /// permission prompt and the precision sheet.
    ///
    /// Refused in every phase but `.idle`, because a session that starts
    /// deletes the journal on disk and every draft this phone owns; and while
    /// that journal is all there is of a finished walk
    /// (``refusesStartOverKeptWalk()``).
    func start(carrying seed: RecordingSeed? = nil) async {
        // Before the seed is kept, because the reset lets go of one.
        if case .failed = phase, sessionID == nil {
            resetSession()
        }
        guard phase == .idle else { return }
        // A retry hands a failed handoff's walk back in as `seed`; any other
        // start lets it go. See ``unclaimedSeed``.
        carriedSeed = seed.flatMap { carried in carried.points.isEmpty ? nil : carried }
        unclaimedSeed = nil
        guard !refusesStartOverKeptWalk() else { return }
        startRequested = true
        phase = .waitingForFix
        switch source.authorization {
        case .notDetermined: source.requestWhenInUseAuthorization()
        case .denied: fail(.locationDenied, endLocationUpdates: false)
        case .authorized: await activateSessionIfPossible()
        }
    }

    func pause() {
        // A pause the app made becomes the hiker's, and is no longer ended
        // for them.
        if isAutoPaused {
            takeOverAutoPause()
            return
        }
        guard phase == .waitingForFix || phase == .recording else { return }
        // A Start still waiting on a prompt has no session to pause, and the
        // one its answer makes would run under the Pause. And a Discard leaves
        // the phase as it was until its end: a Pause in its waits would arm the
        // reminders of a recording being ended.
        guard sessionID != nil, !isDiscarding else { return }
        resetAutoPause()
        phase = .paused
        cancelLiveMatching(clearWindow: false)
        publishSharedRecordingSnapshot(force: true)
        let pausedAt = clock()
        hasParkedPausedSensors = false
        // Told before the journal write, because the prompt this puts up
        // belongs to the tap just made. `parkLocationSensors()` asks for the
        // answer afresh, so a refusal given meanwhile is heard.
        movementReminders?.recordingDidPause(
            at: lastAcceptedPoint?.coordinate,
            on: pausedAt
        )
        enqueueJournalOperation { journal in
            try await journal.pause(at: pausedAt)
        }
        journalQueue.enqueue { [weak self] in
            await self?.parkLocationSensors()
        }
    }

    /// Reopens the journal and marks the resume in it, answering when the walk
    /// resumed. `nil` when the Resume stopped being wanted across one of the
    /// waits, or when the journal would not open, which fails the walk.
    private func reopenJournal(resuming attempt: UUID, of session: UUID) async -> Date? {
        do {
            guard let journal else { throw RecordingFailure.storageUnavailable }
            await journalQueue.drain()
            guard isResumeWanted(attempt, of: session) else { return nil }
            try await journal.reopenForAppending()
            guard isResumeWanted(attempt, of: session) else { return nil }
            let resumedAt = clock()
            await Self.write(to: journal) { try await $0.resume(at: resumedAt) }
            await readJournalWriteFailure()
            return isResumeWanted(attempt, of: session) ? resumedAt : nil
        } catch {
            guard isResumeWanted(attempt, of: session) else { return nil }
            fail(error as? RecordingFailure ?? .storage.logging(error))
            return nil
        }
    }

    /// Whether the Resume `attempt` is still the one wanted, for the session
    /// it was asked about, which is still paused.
    private func isResumeWanted(_ attempt: UUID, of session: UUID) -> Bool {
        resumeID == attempt && sessionID == session && phase == .paused
    }

    func resume() async {
        guard phase == .paused, !isDiscarding, let session = sessionID else { return }
        let attempt = UUID()
        resumeID = attempt
        defer {
            if resumeID == attempt { resumeID = nil }
        }
        // Whoever made the pause, the walk from here is watched for its next
        // stop afresh.
        resetAutoPause()
        // Before any wait: a permission answer landing in one would find the
        // pause still held, and post a Resume reminder for a recording being
        // resumed.
        movementReminders?.recordingDidResume()
        guard source.authorization == .authorized else {
            refuseResume(.locationDenied)
            return
        }
        if !source.hasFullAccuracy {
            await source.requestTemporaryFullAccuracy()
            guard isResumeWanted(attempt, of: session) else { return }
        }
        if let refusal = locationRefusal {
            refuseResume(refusal)
            return
        }
        guard let resumedAt = await reopenJournal(resuming: attempt, of: session) else { return }
        // Asked again, because only this Resume hears of a change made while
        // it waited: see ``locationManagerDidChangeAuthorization(_:)``. The
        // journal has the walk resumed by now, and it is still paused.
        if let refusal = locationRefusal {
            enqueueJournalOperation { journal in
                try await journal.pause(at: resumedAt)
            }
            refuseResume(refusal)
            return
        }
        // Before any recording sensor starts: the watch owns the same
        // `CLLocationManager`, and a recording feed started on top of
        // significant-change monitoring leaves the monitoring behind.
        source.stopMovementWatch()
        let elevationAnchor = lastAcceptedPoint?.elevation
        resumeMark.resume(at: resumedAt)
        // `recentFixes` is kept, so that a photo taken before the pause is
        // still placed by the leg it was taken on.
        lastAcceptedPoint = nil
        // With no accepted point to be newer than, only the window refuses a
        // fix taken while the walk was paused.
        fixWindow?.reopen(at: resumedAt)
        recoveryState = .absent
        startElevationUpdates(anchorElevation: elevationAnchor)
        startMotionUpdates()
        source.startRecordingUpdates(profile: resolvedEnergyProfile())
        phase = stats.pointCount == 0 ? .waitingForFix : .recording
        publishSharedRecordingSnapshot(force: true)
    }

    /// Why Core Location would give this recording no line now, or `nil`.
    private var locationRefusal: RecordingFailure? {
        guard source.authorization == .authorized else { return .locationDenied }
        return source.hasFullAccuracy ? nil : .preciseLocationRequired
    }

    /// A resume refused before it changed anything: the walk is still paused,
    /// and only the app can put right what stopped it.
    ///
    /// It fails, so that the recording screen says why, but its panel stays
    /// up. A Resume tapped on the Lock Screen is refused there by the intent
    /// that asked, after this returns, and ending the panel here would take
    /// that reason, and the walk, off a locked phone. The panel still offers
    /// Resume and Stop, so both have to work: see ``reopenRefusedResume()``.
    private func refuseResume(_ failure: RecordingFailure) {
        fail(failure, endsActivity: false)
        failureIsRefusedResume = true
    }

    /// Whether the recording has failed only because a resume was refused: see
    /// ``refuseResume(_:)``.
    var isResumeRefused: Bool {
        guard case .failed = phase else { return false }
        return failureIsRefusedResume
    }

    /// Puts a walk whose resume was refused back to paused, for the controls
    /// the refusal's panel leaves up, and does nothing to any other. Its
    /// Resume then asks Core Location again, because Precise Location may be
    /// on by now, and its Stop finds a walk it can ask about.
    func reopenRefusedResume() {
        guard isResumeRefused else { return }
        dismissFailure()
    }

    /// Ends the walk and saves it, with the stretches trail matching left a
    /// question on kept for *Edit Route* — see ``RouteAssembly``.
    ///
    /// - Parameters:
    ///   - customName: The name the hiker typed, if any. A name field left as
    ///     it opened is not one — see ``RecordingStopName`` — and with none the
    ///     hike keeps a name it was given on another device.
    ///   - offeredTitle: The app's name for the walk as the stop alert had it,
    ///     which the hike is saved under unless the hiker gave it one. A name
    ///     shown is a promise, and one worked out again at the save could
    ///     differ: the town can answer, and the walk go on, while the alert is
    ///     up. `nil` for a Stop that offered nothing, such as Siri's: see
    ///     ``suggestedTitle(forDistance:shape:startedAt:)``.
    @discardableResult func stop(
        customName: String? = nil,
        offeredTitle: String? = nil
    ) async throws -> Hike {
        // Nor while a Discard is taking the journal: the walk would be reported
        // as saved, and on temporary storage have nothing left to save it from.
        guard isStoppable, !isDiscarding else {
            Self.logger.error("No recording under way to stop")
            throw RecordingFailure.save
        }
        self.offeredTitle = HikeTitle.bounded(offeredTitle)
        // A Resume waiting is no longer wanted. Before any wait.
        resumeID = nil
        guard let journal, sessionStartedAt != nil else {
            let failure = RecordingFailure.storageUnavailable
            fail(failure)
            throw failure
        }
        phase = .saving
        resetAutoPause()
        // Before any wait: a permission answer landing in one would find the
        // pause still held, and post a Resume reminder for a recording that is
        // ending.
        movementReminders?.recordingDidEnd()
        cancelLiveMatching(clearWindow: false)
        cancelTrailGraphPrefetches()
        publishSharedRecordingSnapshot(force: true)
        await pendingFixMergeTask?.value
        pendingFixMergeTask = nil
        // The figures a stop's first minutes are taken back out of, which the
        // Health export and the Lock Screen's last panel read.
        await autoPause.refresh?.value
        autoPause.refresh = nil
        let typedName = Self.normalizedCustomName(customName)
        let session: TrackJournalSession
        do {
            if let sessionID {
                try await mergePendingWidgetFixes(for: sessionID)
            }
            await journalQueue.drain()
            try await journal.finish(at: clock(), customName: typedName, offeredTitle: self.offeredTitle)
            guard let loaded = try await journal.loadSession() else { throw RecordingFailure.storageUnavailable }
            session = loaded
            stopLocationSensors()
        } catch {
            // The journal keeps what it could not write, for the next Stop.
            await readJournalWriteFailure()
            let failure = error as? RecordingFailure ?? .storage.logging(error)
            fail(failure)
            throw failure
        }
        do {
            return try await finishPreparedSession(
                session,
                journal: journal,
                customName: typedName
            )
        } catch {
            fail(error, endLocationUpdates: false)
            throw error
        }
    }

    func discard() async {
        // An answer to a question put up before the journal was asked for
        // again: the recovery has it now. Nor is one left where a Stop from
        // elsewhere is saving the walk, or has, and its journal is kept. Nor a
        // second beside the first, whose end would clear `isDiscarding` for
        // both, and let a save in ahead of the second's removal.
        guard phase != .recovering, phase != .saving, !isDiscarding, keptForNextLaunch == nil else { return }
        guard !isJournalUnreadable else {
            await discardUnreadableJournal()
            return
        }
        // Before any wait, so that a Start or a Resume still waiting finds,
        // when it wakes, that it is no longer wanted. The request goes with
        // the activation: clearing only one would let the authorization
        // callback begin a fresh activation inside these waits, and record on
        // behind an idle recorder. A Resume asked for in them is refused by
        // `isDiscarding`.
        activationID = nil
        resumeID = nil
        isDiscarding = true
        defer { isDiscarding = false }
        startRequested = false
        resetAutoPause()
        cancelLiveMatching(clearWindow: true)
        cancelTrailGraphPrefetches()
        stopLocationSensors()
        await pendingFixMergeTask?.value
        pendingFixMergeTask = nil
        await journalQueue.drain()
        guard let journal else {
            fail(.storageUnavailable, endLocationUpdates: false)
            return
        }
        do {
            try await journal.discard()
            try deleteRecordingHike(sessionID: sessionID)
            endRecordingActivity(.abandoned)
            await clearSharedRecordingState(sessionID: sessionID)
            resetSession()
        } catch let failure as RecordingFailure {
            fail(failure, endLocationUpdates: false)
        } catch {
            fail(.storage.logging(error), endLocationUpdates: false)
        }
    }

    func sceneWillResignActive() {
        // A recovery has nothing here to write, and would publish a walk it
        // has yet to read.
        guard isActive, phase != .recovering, !isJournalUnreadable else { return }
        publishSharedRecordingSnapshot(force: true)
        // Every fix is written as it comes, so only a write that failed can be
        // waiting, and this may be the last chance to make it.
        enqueueJournalOperation { journal in
            try await journal.flush()
        }
    }

    func sceneDidBecomeActive() {
        retryRecovery()
        // As in ``sceneWillResignActive()``. The recovery merges the widget's
        // fixes and publishes the walk itself.
        guard isActive, phase != .recovering, !isJournalUnreadable else { return }
        // The hiker may be back from freeing some storage, and a paused walk
        // has no fix coming to try the write again.
        if journalWriteFailure != nil {
            enqueueJournalOperation { journal in
                try await journal.flush()
            }
        }
        schedulePendingWidgetFixMerge()
        publishSharedRecordingSnapshot(force: true)
    }

    func dismissFailure() {
        guard case .failed = phase else { return }
        guard !canRetrySave else { return }
        // There is no prepared save to retry, so the session goes back to
        // being merely paused.
        if sessionID == nil {
            resetSession()
        } else {
            phase = .paused
        }
    }

    func dismissRecoveryNotice() {
        if recoveryState == .resumed {
            recoveryState = .absent
        }
    }
}
