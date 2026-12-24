//
//  HikeRecorder+AutoPause.swift
//  OpenHikes
//
//  The recorder's half of Auto-Pause: what it does when ``AutoPauseWatch``
//  says the hiker has stopped at a place, or walked on.
//
//  **A pause that began minutes ago.** A stop is decided five minutes into it
//  and counted from when it began. The journal is cut back to the fix it began
//  at (``TrackJournal/pause(backdatedTo:)``), as a pause by hand at that
//  moment would have left it, and the live figures are rebuilt from it. So a
//  replay after a crash, and Stop, reach the boundaries the hiker was shown.
//
//  **A pause that keeps its feed.** Significant location changes, about 500 m
//  apart, cannot pick a walk up at the shop door. So the feed stays as a
//  standing-still recording has it, and the fixes inside the stop go to the
//  watch and not to the track (*Energy policies in force* in AGENTS.md).
//
//  **A pause that is the app's.** Only a pause the app made ends by itself.
//  Pause during one makes it the hiker's, with a pause's parking and its
//  reminder, and so does turning the switch off, or a relaunch that finds the
//  pause in the journal.
//

import CoreLocation
import DequeModule
import Foundation
import OpenHikesShared

/// What the recorder keeps for Auto-Pause between fixes.
struct RecordingAutoPause {
    /// A fix delivered during an auto-pause, with the moment it arrived: a
    /// fix's age is judged against that when the walk away is handed to the
    /// track.
    struct HeldFix {
        let location: CLLocation
        let receivedAt: Date
    }

    /// More than a walk away is ever remembered by (the watch keeps sixteen),
    /// with room for the loose fixes between them.
    static let maximumHeldFixes = 64

    var watch: AutoPauseWatch
    /// Whether the pause in force is one the app made.
    var isPaused = false
    /// The newest ``maximumHeldFixes`` fixes of the pause in force, oldest
    /// first.
    var heldFixes: Deque<HeldFix> = []
    /// Rings at ``AutoPauseWatch/decisionDate``, so a stop no fix arrives
    /// during is still called.
    var timer: Task<Void, Never>?
    /// The rebuild of the live figures an auto-pause starts, held so that
    /// Stop can wait for it.
    var refresh: Task<Void, Never>?
}

extension AutoPauseWatch.Motion {
    init(_ state: RecordingMotionState) {
        switch state {
        case .nonPedestrian: self = .carried
        case .pedestrian: self = .onFoot
        case .stationary: self = .stationary
        case .unknown: self = .unknown
        }
    }
}

extension AutoPauseWatch.Fix {
    /// - Parameter elevation: a barometric height, or `nil` — see
    ///   ``RecordingElevationFilter/isBarometric``.
    init(_ location: CLLocation, elevation: Double?, motion: RecordingMotionState) {
        self.init(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            timestamp: location.timestamp,
            horizontalAccuracy: location.horizontalAccuracy,
            elevation: elevation,
            speed: location.speed >= 0 ? location.speed : nil,
            motion: .init(motion)
        )
    }
}

extension HikeRecorder {
    /// The hiker's switch, read at every decision.
    var isAutoPauseEnabled: Bool {
        defaults.isOn(.autoPause)
    }

    /// Whether the recording is paused by the app, and will resume by itself.
    var isAutoPaused: Bool { phase == .paused && autoPause.isPaused }

    /// Shows the watch a fix delivered to a running recording, kept for the
    /// track or not.
    ///
    /// - Parameter elevation: the height the fix was given, when it was kept.
    /// - Returns: whether the fix made a stop of the place the hiker is at,
    ///   and so joins no track.
    func observeForAutoPause(_ location: CLLocation, kept: Bool, elevation: Double?) -> Bool {
        let fix = AutoPauseWatch.Fix(
            location,
            elevation: elevationFilter.isBarometric ? elevation : nil,
            motion: latestMotionState
        )
        autoPauseEvidence?(.fix(fix, kept: kept))
        guard isAutoPauseEnabled else {
            autoPause.watch.reset()
            return false
        }
        guard case .stopped(let since) = autoPause.watch.observe(fix) else {
            scheduleAutoPauseCheck()
            return false
        }
        return beginAutoPause(since: since)
    }

    /// Asks the watch whether the hiker has stopped with no fix to say so.
    /// Called by the timer below, and at every change of motion.
    func checkAutoPause() {
        guard phase == .recording, isAutoPauseEnabled else { return }
        let motion = AutoPauseWatch.Motion(latestMotionState)
        if case .stopped(let since) = autoPause.watch.tick(at: clock(), motion: motion) {
            beginAutoPause(since: since)
        } else {
            scheduleAutoPauseCheck()
        }
    }

    /// The motion sensors' answer changed.
    func motionDidChange(to state: RecordingMotionState) {
        latestMotionState = state
        autoPauseEvidence?(.motion(.init(state), at: clock()))
        checkAutoPause()
    }

    /// Sets the one timer a stop is called by when no fix arrives during it.
    ///
    /// Never replaced: it asks about whichever place is being watched when it
    /// rings, then sets the next, so a walk costs a wakeup every few minutes.
    /// Once the moment has passed undecided nothing is set, and the next fix
    /// or change of motion asks again.
    private func scheduleAutoPauseCheck() {
        guard autoPause.timer == nil, phase == .recording,
              let date = autoPause.watch.decisionDate else { return }
        let delay = date.timeIntervalSince(clock())
        guard delay > 0 else { return }
        autoPause.timer = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            autoPause.timer = nil
            checkAutoPause()
        }
    }

    /// Pauses the recording from `stoppedAt`, a moment already behind it.
    @discardableResult private func beginAutoPause(since stoppedAt: Date) -> Bool {
        guard phase == .recording, let journal, let sessionID else {
            autoPause.watch.reset()
            return false
        }
        autoPause.timer?.cancel()
        autoPause.timer = nil
        autoPause.isPaused = true
        autoPause.heldFixes = []
        phase = .paused
        cancelLiveMatching(clearWindow: false)
        journalFlushTask?.cancel()
        journalFlushTask = nil
        source.apply(resolvedEnergyProfile())
        enqueueJournalOperation { journal in
            try await journal.pause(backdatedTo: stoppedAt)
        }
        // A recording forgotten after the hike is paused here too, and its
        // feed runs on: the hiker hears of it if the pause lasts.
        movementReminders?.recordingDidAutoPause(since: stoppedAt)
        // The live figures still hold the stop's first minutes. Rebuilt from
        // the journal once the cut above has landed.
        autoPause.refresh = Task { [weak self] in
            await self?.refreshLiveStateAfterJournalMerge(expectedSessionID: sessionID, journal: journal)
        }
        publishSharedRecordingSnapshot(force: true)
        return true
    }

    /// A fix delivered while the app's own pause is in force.
    func observeWhileAutoPaused(_ location: CLLocation, receivedAt now: Date) {
        guard isAutoPauseEnabled else {
            takeOverAutoPause()
            return
        }
        guard LocationFixPolicy.accepts(
            location,
            maximumAge: LocationFixPolicy.foregroundMaximumAge,
            now: now
        ) else { return }
        let fix = AutoPauseWatch.Fix(location, elevation: nil, motion: latestMotionState)
        autoPauseEvidence?(.fix(fix, kept: false))
        autoPause.heldFixes.append(RecordingAutoPause.HeldFix(location: location, receivedAt: now))
        if autoPause.heldFixes.count > RecordingAutoPause.maximumHeldFixes {
            autoPause.heldFixes.removeFirst()
        }
        guard case .departed(let since) = autoPause.watch.observe(fix) else { return }
        endAutoPause(since: since)
    }

    /// Resumes the recording from `resumedAt`, the first fix of the walk away,
    /// and hands the track the fixes of that walk.
    ///
    /// Not ``resume()``, which waits: a wait here would let the next fix in
    /// ahead of the ones held. The resume goes on the journal's queue, where
    /// the points behind it follow in order.
    private func endAutoPause(since resumedAt: Date) {
        let walkedAway = autoPause.heldFixes.filter { $0.location.timestamp >= resumedAt }
        autoPause.isPaused = false
        autoPause.heldFixes = []
        movementReminders?.recordingAutoPauseDidEnd()
        enqueueJournalOperation { journal in
            try await journal.resume(at: resumedAt)
        }
        resumeMark.resume(at: resumedAt)
        lastAcceptedPoint = nil
        fixWindow?.reopen(at: resumedAt)
        phase = stats.pointCount == 0 ? .waitingForFix : .recording
        source.apply(resolvedEnergyProfile())
        for held in walkedAway {
            accept(held.location, receivedAt: held.receivedAt)
        }
        publishSharedRecordingSnapshot(force: true)
    }

    /// Makes the app's pause the hiker's: the sensors are parked and the
    /// resume reminder armed, as ``pause()`` does. The journal already holds
    /// the pause.
    func takeOverAutoPause() {
        guard isAutoPaused else { return }
        resetAutoPause()
        hasParkedPausedSensors = false
        movementReminders?.recordingDidPause(
            at: lastAcceptedPoint?.coordinate,
            on: clock()
        )
        // Redraws ``energyNotice``: the phase stays, and `autoPause` is not
        // observed.
        _ = resolvedEnergyProfile()
        // Behind whatever the journal is still writing of the pause.
        journalQueue.enqueue { [weak self] in
            await self?.parkLocationSensors()
        }
    }

    /// Forgets the watch and any pause of the app's: at a pause or a resume by
    /// hand, and at every way a recording ends.
    func resetAutoPause() {
        autoPause.timer?.cancel()
        autoPause.timer = nil
        autoPause.isPaused = false
        autoPause.heldFixes = []
        autoPause.watch.reset()
    }
}
