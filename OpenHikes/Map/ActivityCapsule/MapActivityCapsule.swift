//
//  MapActivityCapsule.swift
//  OpenHikes
//
//  The recording or the walk under way, on the map, wherever its own screen is
//  not the one in front: Stop or End, Pause or Resume, and what it is doing,
//  in one capsule. By the owner's decision it and the activity's own screen's
//  bar are never up together, and it stands at the foot of the map's leading
//  column, with Stop first. A tap on its status goes back to the screen.
//
//  Stop is beside Pause because Stop asks first (``RecordingStopQuestion``). A
//  recording outranks a walk, as on every surface (*The app* in `AGENTS.md`).
//

import Foundation
import Observation
import OpenHikesData

@MainActor
@Observable
final class MapActivityCapsule {
    /// What the capsule stands for.
    enum Activity: Equatable {
        case recording
        /// The walk along the hike with this id.
        case walk(hikeID: UUID)
    }

    /// Nonisolated for the reason ``LocationManager``'s is.
    nonisolated deinit { /* intentionally empty */ }

    let recorder: HikeRecorder
    let walk: TrailWalkSession
    let recordingStop: RecordingStopQuestion
    let walkEnd: WalkEndQuestion
    private let openRequests: HikeOpenRequests

    /// The sheet whose top screen says whether the activity's own screen is up.
    /// Observed, so the capsule is decided again once it is set.
    private weak var screens: SheetPresentation?

    init(
        recorder: HikeRecorder,
        walk: TrailWalkSession,
        recordingStop: RecordingStopQuestion,
        walkEnd: WalkEndQuestion,
        openRequests: HikeOpenRequests
    ) {
        self.recorder = recorder
        self.walk = walk
        self.recordingStop = recordingStop
        self.walkEnd = walkEnd
        self.openRequests = openRequests
    }

    func follow(_ sheet: SheetPresentation) {
        guard screens !== sheet else { return }
        screens = sheet
    }

    /// What the capsule stands for now, or `nil` when it stands down. It moves
    /// when an activity starts or ends and when a screen is pushed or popped,
    /// never per fix.
    var activity: Activity? {
        Self.activity(
            recordingLive: recorder.isActive,
            recordingOnTop: screens?.isRecordingPresented ?? false,
            walkedHikeID: walk.phase == nil ? nil : walk.walkedHikeID,
            hikeOnTop: screens?.presentedHikeID
        )
    }

    /// The rule, apart from the objects it reads, for the suite.
    nonisolated static func activity(
        recordingLive: Bool,
        recordingOnTop: Bool,
        walkedHikeID: UUID?,
        hikeOnTop: UUID?
    ) -> Activity? {
        if recordingLive {
            return recordingOnTop ? nil : .recording
        }
        guard let walkedHikeID, hikeOnTop != walkedHikeID else { return nil }
        return .walk(hikeID: walkedHikeID)
    }

    /// The status's tap: the activity's own screen.
    func openActivity() {
        switch activity {
        case .recording: openRequests.openRecording()
        case let .walk(hikeID): openRequests.open(hikeID: hikeID)
        case nil: break
        }
    }

    // MARK: The buttons

    /// Which of Pause and Resume the capsule offers.
    enum PauseControl: Equatable {
        case pause
        case resume
    }

    /// What the capsule's buttons are for, which moves only with a phase.
    struct Controls: Equatable {
        let activity: Activity
        /// Not while a recording is being recovered or saved, or has failed.
        let offersStop: Bool
        /// Pause or Resume, or neither while there is nothing to pause.
        let pause: PauseControl?
    }

    /// What the capsule's buttons are for now, or `nil` when it stands down.
    var controls: Controls? {
        switch activity {
        case .recording:
            Controls(
                activity: .recording,
                offersStop: recorder.isStoppable,
                pause: Self.pause(for: recorder.phase, hasSession: recorder.sessionStartedAt != nil)
            )
        case let .walk(hikeID):
            Controls(
                activity: .walk(hikeID: hikeID),
                offersStop: walk.phase != nil,
                pause: walk.phase.map { $0 == .following ? .pause : .resume }
            )
        case nil:
            nil
        }
    }

    /// Neither while a Start still waits on the hiker's answer to a location
    /// prompt, with no session to pause.
    nonisolated static func pause(for phase: HikeRecorder.Phase, hasSession: Bool) -> PauseControl? {
        switch phase {
        case .waitingForFix where !hasSession: nil
        case .waitingForFix, .recording: .pause
        case .paused: .resume
        case .idle, .recovering, .saving, .failed: nil
        }
    }

    /// Stop or End: asks the question the activity's own bar asks.
    func stop() {
        switch activity {
        case .recording: Task { await recordingStop.ask() }
        case .walk: walkEnd.ask()
        case nil: break
        }
    }

    /// Pause or Resume.
    func togglePause() {
        switch activity {
        case .recording:
            if recorder.phase == .paused {
                Task { await recorder.resume() }
            } else {
                recorder.pause()
            }
        case .walk:
            walkEnd.togglePhase()
        case nil:
            break
        }
    }

    // MARK: What it says

    /// The phase, in the words the activity's screen uses.
    var statusTitle: String {
        switch activity {
        case .recording, nil:
            recorder.phase.accessibilityTitle
        case .walk:
            (walk.phase ?? .following).title
        }
    }

    /// The clock and, for a recording, the distance, at the moment of asking, for
    /// VoiceOver: UIKit cannot read the status's self-ticking text.
    var statusFigures: String {
        switch activity {
        case .recording, nil:
            let distance = Measurement(value: recorder.stats.distanceMeters, unit: UnitLength.meters)
                .formatted(.measurement(width: .wide, usage: .road))
            guard recorder.sessionStartedAt != nil else { return distance }
            return "\(HikeFormat.duration(recorder.elapsedSeconds())), \(distance)"
        case .walk:
            return HikeFormat.duration(walk.activeSeconds())
        }
    }
}
