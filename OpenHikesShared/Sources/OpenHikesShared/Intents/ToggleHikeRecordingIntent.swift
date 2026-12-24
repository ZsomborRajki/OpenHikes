//
//  ToggleHikeRecordingIntent.swift
//  OpenHikesShared
//
//  The action of the Control Center control. It is in this package because the
//  widget extension draws the control and the app performs it. The protocol
//  leads back to the app's recorder, and nothing here holds recording state.
//

import AppIntents

/// The app's side of the Control Center control and of the Live Activity's
/// buttons.
@preconcurrency
@MainActor
public protocol HikeRecordingControlHandling: Sendable {
    /// Starts or stops the hiker's hike, whichever the recorder's own phase
    /// calls for when this runs.
    ///
    /// - Parameter canPromptForLocation: whether Core Location's prompts can be
    ///   shown from here. With `false`, a start that would need one answers
    ///   ``HikeRecordingControlOutcome/requiresForegroundAuthorization``.
    func toggleHikeRecording(
        canPromptForLocation: Bool
    ) async throws -> HikeRecordingControlOutcome

    /// Performs a Live Activity button's `action` against the recorder. It does
    /// not throw, because a `LiveActivityIntent` has nowhere to show an error:
    /// every failure comes back as something the panel can draw.
    func performHikeActivityControl(
        _ action: HikeActivityControlAction
    ) async -> HikeActivityControlOutcome
}

public enum HikeRecordingControlOutcome: Equatable, Sendable {
    case completed
    case requiresForegroundAuthorization
}

public struct ToggleHikeRecordingIntent: AppIntent, ForegroundContinuableIntent {
    public static let title: LocalizedStringResource = "Toggle Hike Recording"
    @available(iOS 26.0, macOS 26.0, watchOS 26.0, visionOS 26.0, *) public static let supportedModes: IntentModes = [
        .background,
        .foreground(.dynamic),
    ]

    @Dependency private var recordingControl: any HikeRecordingControlHandling

    public init() {
        // Required for App Intents metadata construction.
    }

    /// The second call is made in the same `perform()`, once the app is in front,
    /// so that it can put the prompt up
    /// (``ForegroundContinuableIntent/askToContinueInForeground(_:)``).
    public func perform() async throws -> some IntentResult {
        switch try await recordingControl.toggleHikeRecording(
            canPromptForLocation: false
        ) {
        case .completed:
            return .result()
        case .requiresForegroundAuthorization:
            try await askToContinueInForeground(
                IntentDialog(
                    "OpenHikes needs your location before it can record a hike."
                )
            )
            _ = try await recordingControl.toggleHikeRecording(
                canPromptForLocation: true
            )
            return .result()
        }
    }
}
