//
//  RecordingIntents.swift
//  OpenHikes
//
//  Start, pause, resume and stop, without taking the phone out.
//
//  All four run in the background. Start and resume go on in the app when they
//  would meet a location prompt, which only the foreground can show.
//

import AppIntents
import Foundation
import OpenHikesShared

struct StartHikeRecordingIntent: AppIntent, ForegroundContinuableIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Start Hike Recording"
    // The category has a key of its own because a status badge also says
    // "Recording", and Spanish tells the two apart («Grabando», «Grabación»).
    static let description = IntentDescription(
        "Starts recording a new hike, with the screen off and the phone in your pocket.",
        categoryName: LocalizedStringResource("intent.category.recording", defaultValue: "Recording")
    )
    @available(iOS 26.0, *) static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Dependency var appCoordinator: HikeIntentCoordinator

    func perform() async throws -> some IntentResult & ProvidesDialog {
        if await coordinator.authorization.needsForeground {
            try await askToContinueInForeground(
                IntentDialog("OpenHikes needs your location before it can record a hike.")
            )
        }
        let recording = try await coordinator.startRecording()
        return .result(dialog: IntentDialog("\(Self.confirmation(for: recording))"))
    }

    /// A recording that has just started has no figures for a summary.
    nonisolated private static func confirmation(for recording: LiveRecordingReport) -> String {
        guard let trailName = recording.trailName, !trailName.isEmpty else {
            return String(localized: "Recording your hike.")
        }
        return String(localized: "Recording your hike on \(trailName).")
    }
}

struct PauseHikeRecordingIntent: AppIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Pause Hike Recording"
    static let description = IntentDescription(
        "Pauses the hike being recorded, and turns the GPS off until you resume.",
        categoryName: LocalizedStringResource("intent.category.recording", defaultValue: "Recording")
    )
    @available(iOS 26.0, *) static let supportedModes: IntentModes = .background

    @Dependency var appCoordinator: HikeIntentCoordinator

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let recording = try await coordinator.pauseRecording()
        return .result(dialog: IntentDialog("\(recording.spokenSummary)"))
    }
}

struct ResumeHikeRecordingIntent: AppIntent, ForegroundContinuableIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Resume Hike Recording"
    static let description = IntentDescription(
        "Picks the paused hike back up where you left it.",
        categoryName: LocalizedStringResource("intent.category.recording", defaultValue: "Recording")
    )
    @available(iOS 26.0, *) static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Dependency var appCoordinator: HikeIntentCoordinator

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Resuming meets the same accuracy prompt starting does.
        if await coordinator.authorization.needsForeground {
            try await askToContinueInForeground(
                IntentDialog("OpenHikes needs your location before it can pick your hike back up.")
            )
        }
        let recording = try await coordinator.resumeRecording()
        return .result(dialog: IntentDialog("\(recording.spokenSummary)"))
    }
}

struct StopHikeRecordingIntent: AppIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Stop Hike Recording"
    static let description = IntentDescription(
        "Stops the hike being recorded and saves it.",
        categoryName: LocalizedStringResource("intent.category.recording", defaultValue: "Recording")
    )
    @available(iOS 26.0, *) static let supportedModes: IntentModes = .background

    @Dependency var appCoordinator: HikeIntentCoordinator

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let stopped = try await coordinator.stopRecording()
        return .result(dialog: IntentDialog("\(stopped.spokenConfirmation)"))
    }
}
