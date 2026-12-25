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
//  It runs in the background, as ``StartHikeRecordingIntent`` does, and
//  ``HikeOpenRequests`` keeps nothing for later. A process the system launched
//  in the background to run this has no view tree listening: the trail is not
//  opened there, and the dialog names it all the same.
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
        if try await coordinator.startNeedsForeground() {
            try await askToContinueInForeground(
                IntentDialog("OpenHikes needs your location before it can record a hike.")
            )
        }
        // The trail first, so that its route is drawn as the recording starts.
        await requests.open(hikeID: hike.id)
        let recording = try await coordinator.startRecording()
        return .result(
            dialog: IntentDialog("\(Self.confirmation(following: hike.name, recording: recording))")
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
            // An entity with no name: what `StartHikeRecordingIntent` says.
            return recording.trailName.map { String(localized: "Recording your hike on \($0).") }
                ?? String(localized: "Recording your hike.")
        }
        return String(localized: "Recording your hike, following \(trailName).")
    }
}
