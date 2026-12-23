//
//  WatchPhoneRecording.swift
//  OpenHikesShared
//
//  The phone's own recording, as the watch shows it, and the buttons that drive
//  it. The phone's `HikeRecorder` stays the one authority: the watch holds no
//  state of its own for it (``WatchRecordedWalk``).
//
//  ``elapsedSeconds`` is the walk's clock as of ``updatedAt``, and the watch
//  runs it forward itself, so a message is needed only when a figure changes.
//

import Foundation

public struct WatchPhoneRecording: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    /// How long the phone waits between ordinary updates: the Live Activity's
    /// floor. A state change made on the phone waits for the next update too.
    /// One made from the watch does not: the reply to its command carries it.
    public static let updateFloorSeconds: TimeInterval = 20

    /// What the phone's recorder is doing. The raw values cross the link.
    public enum State: String, Codable, Sendable {
        /// Distinct from no phone, which the watch knows from the link.
        case idle = "idle"
        case paused = "paused"
        case recording = "recording"
    }

    public let schemaVersion: Int

    public var state: State
    public var elapsedSeconds: TimeInterval
    public var distanceMeters: Double
    public var trailName: String?
    /// Whether ``trailName`` describes a match newer fixes have overtaken, so
    /// the watch can hedge as the phone's own screen does.
    public var isTrailNameStale: Bool
    public var updatedAt: Date

    public init(
        state: State,
        elapsedSeconds: TimeInterval = 0,
        distanceMeters: Double = 0,
        trailName: String? = nil,
        isTrailNameStale: Bool = false,
        updatedAt: Date = .now
    ) {
        self.state = state
        self.elapsedSeconds = elapsedSeconds
        self.distanceMeters = distanceMeters
        self.trailName = trailName
        self.isTrailNameStale = isTrailNameStale
        self.updatedAt = updatedAt
        schemaVersion = Self.currentSchemaVersion
    }

    public static func idle(at date: Date = .now) -> Self {
        Self(state: .idle, updatedAt: date)
    }

    public var isActive: Bool {
        switch state {
        case .paused, .recording: true
        case .idle: false
        }
    }

    /// The instant the watch's own stopwatch should count from, or `nil` while
    /// paused.
    public var clockAnchor: Date? {
        guard state == .recording else { return nil }
        return updatedAt.addingTimeInterval(-elapsedSeconds)
    }
}

/// A button on the watch, on its way to the phone's recorder.
public struct WatchRecordingCommand: SharedPayload, Equatable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum Action: String, Codable, Sendable, CaseIterable {
        case pause = "pause"
        case resume = "resume"
        case stop = "stop"
    }

    public let schemaVersion: Int

    /// Matches an answer to the press that earned it: see ``WatchCommandWait``.
    public var id: UUID
    public var action: Action

    public init(action: Action, id: UUID = UUID()) {
        self.action = action
        self.id = id
        schemaVersion = Self.currentSchemaVersion
    }
}

/// What the phone did about a command. Always carries the resulting state, so a
/// refused command corrects the watch's screen too.
public struct WatchCommandOutcome: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int

    public var commandID: UUID
    /// `nil` when the command did what it said. Otherwise `HikeIntentFailure`'s
    /// sentence about why not.
    public var refusal: String?
    public var recording: WatchPhoneRecording

    public init(
        commandID: UUID,
        recording: WatchPhoneRecording,
        refusal: String? = nil
    ) {
        self.commandID = commandID
        self.recording = recording
        self.refusal = refusal
        schemaVersion = Self.currentSchemaVersion
    }
}
