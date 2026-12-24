//
//  WatchRecordingMirror.swift
//  OpenHikes
//
//  Keeping a watch's picture of this phone's recording up to date, and turning
//  a button on the watch into a call on the recorder. Both go through
//  `HikeIntentCoordinator`, never to `HikeRecorder`, so the watch shows exactly
//  what Siri says and keeps the coordinator's rules.
//
//  The publisher is a loop rather than an observer, which would fire on every
//  GPS fix. It runs only while the watch app is reachable, which on iOS means
//  in the foreground.
//
//  An unchanged reading is not sent again, so the baseline it is compared with
//  has to be forgotten whenever the watch may not have it:
//
//  - After every command. A reply can be lost while the watch stays reachable,
//    and is no evidence that the watch received its state.
//  - When the watch goes out of reach, because it then drops its copy.
//

import Foundation
import OpenHikesShared
import os

@MainActor
final class WatchRecordingMirror {
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "WatchMirror")

    /// Weak: it is registered with `AppDependencyManager`.
    private weak var coordinator: HikeIntentCoordinator?
    /// What to do with a fresh reading. Handed in, so this type can be driven
    /// without a `WCSession`.
    private let publish: @MainActor (WatchPhoneRecording) -> Void
    /// Reads the recording in place of the coordinator, for a suite that has to
    /// hold a read while the watch goes and comes back. `nil` in the app.
    private let readsState: (@MainActor () async -> WatchPhoneRecording)?

    private var pump: Task<Void, Never>?
    /// The last reading sent, so an unchanged one is not sent again.
    private var lastPublished: Reading?

    init(
        coordinator: HikeIntentCoordinator?,
        publish: @escaping @MainActor (WatchPhoneRecording) -> Void,
        readsState: (@MainActor () async -> WatchPhoneRecording)? = nil
    ) {
        self.coordinator = coordinator
        self.publish = publish
        self.readsState = readsState
    }

    deinit { pump?.cancel() }

    func reachabilityChanged(to isReachable: Bool) {
        guard isReachable else {
            pump?.cancel()
            pump = nil
            // Kept, it would suppress the publish that refills the watch's
            // screen when a hiker standing still comes back into range.
            lastPublished = nil
            return
        }
        guard pump == nil else { return }
        pump = Task { [weak self] in
            // At once, because the watch's screen is empty until something
            // arrives.
            await self?.publishCurrentState()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(WatchPhoneRecording.updateFloorSeconds))
                guard !Task.isCancelled else { return }
                await self?.publishCurrentState()
            }
        }
    }

    func publishCurrentState() async {
        let reading = await currentReading()
        // A read can outlast its loop, when the watch goes out of range
        // meanwhile. Taken as sent, its answer would be the baseline that
        // suppresses the next loop's first reading.
        guard !Task.isCancelled else { return }
        guard !reading.saysTheSame(as: lastPublished) else { return }
        lastPublished = reading
        publish(reading.recording)
    }

    /// Performs a command and answers with what happened. The state is read
    /// back afterwards, because the recorder reports a refusal by moving to a
    /// phase rather than by throwing.
    func perform(_ command: WatchRecordingCommand) async -> WatchCommandOutcome {
        guard let coordinator else {
            return WatchCommandOutcome(
                commandID: command.id,
                recording: .idle(),
                refusal: String(localized: "OpenHikes isn’t ready on your iPhone yet.")
            )
        }
        var refusal: String?
        do {
            switch command.action {
            case .pause: _ = try await coordinator.pauseRecording()
            case .resume: _ = try await coordinator.resumeRecording()
            case .stop: _ = try await coordinator.stopRecording()
            }
        } catch {
            // `HikeIntentFailure`'s own sentence, short enough for a watch
            // because it is written to be read out loud.
            refusal = error.errorDescription
            Self.logger.debug(
                """
                A watch \(command.action.rawValue, privacy: .public) was refused: \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
        let reading = await currentReading()
        // Even an identical push from before the command: a recording can begin
        // on the phone and be stopped from the watch between two ticks.
        lastPublished = nil
        return WatchCommandOutcome(
            commandID: command.id,
            recording: reading.recording,
            refusal: refusal
        )
    }

    /// What the phone's recorder is doing, as the watch's payload. Every
    /// refusal reads as idle, because there is then no running hike to show.
    private func currentReading() async -> Reading {
        if let readsState { return Reading(recording: await readsState(), session: nil) }
        guard let coordinator else { return Reading(recording: .idle(), session: nil) }
        do {
            let report = try await coordinator.mirroredRecording()
            return Reading(
                recording: WatchPhoneRecording(
                    state: report.isPaused ? .paused : .recording,
                    elapsedSeconds: report.elapsed,
                    distanceMeters: report.distance.converted(to: .meters).value,
                    trailName: report.trailName,
                    isTrailNameStale: report.isTrailNameStale
                ),
                session: report.sessionID
            )
        } catch {
            return Reading(recording: .idle(), session: nil)
        }
    }
}

/// A reading, and the recording it is of. The session stays on the phone, only
/// to tell a new recording from the last reading when the two show the same.
private struct Reading {
    let recording: WatchPhoneRecording
    /// ``LiveRecordingReport/sessionID``. `nil` when nothing is recording, and
    /// also while a Start still waits for its prompts, which already reads as
    /// recording. The first reading with a session is then sent although it
    /// shows the same, so that the watch's clock counts from when the recording
    /// began.
    let session: UUID?

    func saysTheSame(as other: Self?) -> Bool {
        guard let other else { return false }
        return session == other.session && recording.matchesFigures(of: other.recording)
    }
}

private extension WatchPhoneRecording {
    /// Whether this reading says the same as `other` about everything a hiker
    /// can see. Not `==`, because `updatedAt` moves on every read. The clock is
    /// left out too: the watch runs it forward itself.
    func matchesFigures(of other: WatchPhoneRecording) -> Bool {
        state == other.state
            && Int(distanceMeters) == Int(other.distanceMeters)
            && trailName == other.trailName
            && isTrailNameStale == other.isTrailNameStale
    }
}
