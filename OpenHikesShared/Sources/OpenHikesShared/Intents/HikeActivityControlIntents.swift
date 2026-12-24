//
//  HikeActivityControlIntents.swift
//  OpenHikesShared
//
//  Pause and Resume, from the Live Activity that shows the recording.
//
//  The types are in this package because the widget extension that draws the
//  buttons and the app that performs them both compile them. They reach the
//  app's recorder through ``HikeRecordingControlHandling``, and nothing here
//  holds recording state.
//
//  **Stop is a link, not an intent**, by the owner's decision. The app's Stop
//  asks first, for a name or a discard, and a button on the Lock Screen can ask
//  nothing: an intent would end a walk on a tap made in a pocket, with no way
//  back. ``TrailWidgetDeepLink/stopRecordingURL()`` opens the app with that
//  question up.
//
//  **A refusal is drawn on the panel.** A resume without precise location fails
//  with `.preciseLocationRequired`, because the prompt cannot be shown from the
//  background, and a `LiveActivityIntent` has no `continueInForeground(_:)` to
//  fall back on, as ``ToggleHikeRecordingIntent`` has. Carried back as an
//  outcome, the refusal is said; otherwise the tap does nothing in silence.
//

import AppIntents

/// What a tap on the panel asked for.
public enum HikeActivityControlAction: String, Sendable {
    case pause = "pause"
    case resume = "resume"
}

/// Why a tap could not do what it said.
///
/// A closed set and not a message, because the panel's payload has 4 KB; the
/// words are `HikeActivityControls.wording(for:)`'s. A case crosses the wire in
/// the activity's content state, so its raw value is not to be renamed.
public enum HikeActivityControlRefusal: String, Codable, Hashable, Sendable {
    /// The recorder refused for a reason the panel has no room to explain.
    case failed = "failed"
    /// Precise location is off, and the prompt for it cannot be shown from
    /// here.
    case needsPreciseLocation = "needsPreciseLocation"
    /// The recording ended before the tap landed.
    case notRecording = "notRecording"
}

public enum HikeActivityControlOutcome: Equatable, Sendable {
    case completed
    case refused(HikeActivityControlRefusal)
}

// `LiveActivityIntent` is unavailable on macOS, where `swift test` compiles this
// package, so everything a test can assert is above this line.
#if os(iOS)

/// Pauses the recording the panel is showing.
public struct PauseHikeActivityIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Pause Hike"
    // periphery:ignore - an optional `AppIntent` requirement, read through
    // the AppIntents metadata rather than by any call site.
    public static let description = IntentDescription(
        "Pauses the hike being recorded, from its Lock Screen panel.",
        categoryName: "Recording"
    )
    public static let isDiscoverable = false

    @Dependency private var activityControl: any HikeRecordingControlHandling

    public init() {
        // Required for App Intents metadata construction.
    }

    public func perform() async -> some IntentResult {
        _ = await activityControl.performHikeActivityControl(.pause)
        return .result()
    }
}

/// Resumes the recording the panel is showing.
public struct ResumeHikeActivityIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Resume Hike"
    // periphery:ignore - an optional `AppIntent` requirement, read through
    // the AppIntents metadata rather than by any call site.
    public static let description = IntentDescription(
        "Resumes the paused hike, from its Lock Screen panel.",
        categoryName: "Recording"
    )
    public static let isDiscoverable = false

    @Dependency private var activityControl: any HikeRecordingControlHandling

    public init() {
        // Required for App Intents metadata construction.
    }

    public func perform() async -> some IntentResult {
        _ = await activityControl.performHikeActivityControl(.resume)
        return .result()
    }
}

#endif
