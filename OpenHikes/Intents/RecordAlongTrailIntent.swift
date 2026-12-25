//
//  RecordAlongTrailIntent.swift
//  OpenHikes
//
//  Starts a recording, and asks for the trail the hiker named to be opened.
//
//  The dialog names that trail, because the screen will not: a live recording
//  outranks the selected trail on every surface, so the widget shows the
//  recording from the moment this runs.
//
//  It runs in the background, as ``StartHikeRecordingIntent`` does. A process
//  the system launched only for this has no view to open the trail in, and
//  ``HikeOpenRequests`` keeps it for the first there is.
//

import AppIntents
import Foundation
import OpenHikesShared

/// Not `nonisolated`, for the reason ``OpenHikeIntent`` gives.
struct RecordAlongTrailIntent: AppIntent, ForegroundContinuableIntent, HikeCoordinatingIntent, HikeOpeningIntent {
    static let title: LocalizedStringResource = "Record Along a Trail"
    static let description = IntentDescription(
        "Starts recording a hike and follows one of your saved trails.",
        categoryName: LocalizedStringResource("intent.category.recording", defaultValue: "Recording")
    )
    /// As ``StartHikeRecordingIntent``'s: location's prompt cannot be shown from
    /// the background.
    @available(iOS 26.0, *) static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Parameter(title: "Trail") var hike: HikeEntity

    @Dependency var appCoordinator: HikeIntentCoordinator

    @Dependency var openRequests: HikeOpenRequests

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let needsForeground = try await coordinator.startNeedsForeground()
        // Before anybody is asked to open the app for it: a shortcut can outlive
        // the hike it names.
        _ = try await coordinator.finishedHike(withID: hike.id)
        if needsForeground {
            try await askToContinueInForeground(
                IntentDialog("OpenHikes needs your location before it can record a hike.")
            )
        }
        let recording = try await coordinator.startRecording()
        // Again, because another device can have deleted it while location's
        // prompt was up.
        let trail = try? await coordinator.finishedHike(withID: hike.id)
        if let trail {
            // After the start, which can be refused, and which takes the map's
            // selection for the recording. Kept for a view, it is let go of once
            // that recording has ended: whoever opens the app then is not
            // following it.
            await requests.open(hikeID: trail.id, keptWhile: { [coordinator] in coordinator.isUnderWay(recording) })
        }
        return .result(
            dialog: IntentDialog("\(Self.confirmation(following: trail?.name ?? "", recording: recording))")
        )
    }

    /// Names the trail **the hiker asked for**, and not
    /// ``LiveRecordingReport/trailName``, which is the path the live matcher has
    /// found, and usually nothing yet as a recording starts.
    nonisolated static func confirmation(
        following trailName: String,
        recording: LiveRecordingReport
    ) -> String {
        guard !trailName.isEmpty else {
            // Gone since the start, or without a name: what
            // `StartHikeRecordingIntent` says.
            return recording.trailName.map { String(localized: "Recording your hike on \($0).") }
                ?? String(localized: "Recording your hike.")
        }
        return String(localized: "Recording your hike, following \(trailName).")
    }
}
