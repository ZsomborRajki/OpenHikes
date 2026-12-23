//
//  HikeActivityAttributes.swift
//  OpenHikesShared
//
//  The payload behind the Lock Screen and Dynamic Island Live Activity, for a
//  recording and for a followed trail. ``SharedRecordingSnapshot`` and
//  ``SharedTrailSnapshot`` build it, and ``TrailWidgetMetric`` formats it, as
//  they do for the widget.
//
//  It carries no polyline: ActivityKit allows the attributes and the content
//  state 4 KB together, and the widget's decimated route is far over that.
//
//  The type's *name* is a storage contract. ActivityKit finds a running
//  activity by it, so a rename strands every one a previous build started.
//
//  The `ActivityAttributes` conformance is in
//  `HikeActivityAttributes+ActivityKit.swift`, because the protocol is
//  unavailable on macOS, where `swift test` compiles this package.
//

import Foundation

public struct HikeActivityAttributes: Codable, Hashable, Sendable {
    /// What the activity is about, for its whole life: ActivityKit replaces only
    /// the ``ContentState``.
    ///
    /// One attributes type with two subjects, because the system should show one
    /// activity whichever is under way.
    public enum Subject: Codable, Hashable, Sendable {
        case recording(sessionID: UUID)
        case following(hikeID: UUID)

        public var isRecording: Bool {
            if case .recording = self { return true }
            return false
        }

        /// The followed trail's hike. A recording has a session and no saved hike.
        public var hikeID: UUID? {
            if case .following(let id) = self { return id }
            return nil
        }
    }

    public var subject: Subject
    /// The trail's name, or what to call a recording that has no name yet.
    public var title: String
    /// The route's tint, as on the map and in the widget.
    public var tintHex: String
    /// When the walk started. A plain follow uses it only to order activities.
    public var startedAt: Date
    /// The followed trail's length. `nil` for a recording, which has no end to
    /// measure against.
    public var routeDistanceMeters: Double?

    public init(
        subject: Subject,
        title: String,
        tintHex: String,
        startedAt: Date,
        routeDistanceMeters: Double? = nil
    ) {
        self.subject = subject
        self.title = title
        self.tintHex = tintHex
        self.startedAt = startedAt
        self.routeDistanceMeters = routeDistanceMeters
    }

    /// Everything that changes while the activity runs.
    ///
    /// ActivityKit allows one `ContentState` for an attributes type, so what only
    /// one subject has is optional, and a `nil` leaves its chip out.
    public struct ContentState: Codable, Hashable, Sendable {
        /// What a recording, or a walk along a followed trail, is doing. The raw
        /// values are written out because they cross to the widget's process.
        public enum RunState: String, Codable, Hashable, Sendable {
            case running = "running"
            case paused = "paused"
            case finished = "finished"
        }

        /// Meters walked by a recording, or the position along a followed trail.
        public var distanceMeters: Double
        public var elevationGainMeters: Double?
        /// The trail's height where the hiker was matched, for a follow alone. Read
        /// off the route's profile, never from GPS.
        public var currentElevationMeters: Double?
        public var averageSpeedMetersPerSecond: Double?
        public var pointCount: Int?
        /// How far the last matched fix sat from the trail. `nil` means no usable
        /// fix: off the route, or none yet.
        public var offRouteMeters: Double?
        /// For a walk along a trail alone: how much of the trail it has *covered*,
        /// where ``distanceMeters`` is the hiker's position. The two differ on an
        /// out-and-back walked from the turn.
        public var coveredFractionComplete: Double?
        /// For a walk along a trail alone: how long the rest takes
        /// (``SharedTrailSnapshot/Walk/secondsLeft``). No reason for an update of its
        /// own: it moves with the figures that are, and goes along with theirs.
        public var secondsLeft: TimeInterval?
        /// For a walk along a trail alone: how far it is to the end the walk is going
        /// for (``SharedTrailSnapshot/Walk/metersLeft``).
        ///
        /// No reason for an update either. It moves with ``distanceMeters``, except
        /// where a walk turns round, and the next few meters then send the jump.
        public var metersLeft: Double?
        /// `finished` is apart from `paused` because a saved recording stays on the
        /// Lock Screen for a few minutes, and "Paused" would say that the hike is
        /// still waiting.
        public var runState: RunState

        public var isPaused: Bool { runState == .paused }

        /// Whether the clock runs. A finished walk's elapsed time is a result.
        public var isTicking: Bool { runState == .running }
        /// `HikeRecorder.elapsedSeconds()`, or a walk's active time. A duration and
        /// not a start date, so that every update anchors the ticking clock again
        /// (``timerStart``).
        public var elapsedSeconds: TimeInterval
        public var updatedAt: Date
        /// What the last tap on one of the panel's buttons could not do, which has
        /// nowhere else to be said (``HikeActivityControlRefusal``). Cleared by the
        /// next change of ``runState``.
        public var controlRefusal: HikeActivityControlRefusal?

        public init(
            distanceMeters: Double,
            elevationGainMeters: Double? = nil,
            currentElevationMeters: Double? = nil,
            averageSpeedMetersPerSecond: Double? = nil,
            pointCount: Int? = nil,
            offRouteMeters: Double? = nil,
            coveredFractionComplete: Double? = nil,
            secondsLeft: TimeInterval? = nil,
            metersLeft: Double? = nil,
            runState: RunState = .running,
            elapsedSeconds: TimeInterval = 0,
            updatedAt: Date = .now,
            controlRefusal: HikeActivityControlRefusal? = nil
        ) {
            self.distanceMeters = distanceMeters
            self.elevationGainMeters = elevationGainMeters
            self.currentElevationMeters = currentElevationMeters
            self.averageSpeedMetersPerSecond = averageSpeedMetersPerSecond
            self.pointCount = pointCount
            self.offRouteMeters = offRouteMeters
            self.coveredFractionComplete = coveredFractionComplete
            self.secondsLeft = secondsLeft
            self.metersLeft = metersLeft
            self.runState = runState
            self.elapsedSeconds = elapsedSeconds
            self.updatedAt = updatedAt
            self.controlRefusal = controlRefusal
        }

        /// Where a live timer counts from to read ``elapsedSeconds`` at
        /// ``updatedAt``. The system ticks `Text(timerInterval:)`, so the clock costs
        /// no updates.
        public var timerStart: Date {
            updatedAt.addingTimeInterval(-elapsedSeconds)
        }
    }

    /// Where tapping the activity goes, by the widget's own links.
    public var deepLink: URL? {
        switch subject {
        case .recording: TrailWidgetDeepLink.recordingURL()
        case .following(let hikeID): TrailWidgetDeepLink.url(hikeID: hikeID)
        }
    }
}
