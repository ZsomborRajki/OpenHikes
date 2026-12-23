//
//  SharedRecordingSnapshot.swift
//  OpenHikesShared
//
//  The live recording payload shared by the app and widget. Separate from
//  SharedTrailSnapshot, so that neither payload is read as the other.

import Foundation

public struct SharedRecordingSnapshot: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int

    public var sessionID: UUID
    public var startedAt: Date
    public var distanceMeters: Double
    public var pointCount: Int
    /// Cumulative climb so far, summed between consecutive accepted fixes that
    /// carried a trusted altitude. `nil` until the recording has two of them.
    public var elevationGainMeters: Double?
    /// Distance over the time actually spent recording, pauses left out.
    public var averageSpeedMetersPerSecond: Double?
    /// The recording's clock at ``updatedAt``, as
    /// `HikeRecorder.elapsedSeconds()` reports it. `nil` from a writer that
    /// sent none.
    ///
    /// Carried and not taken off ``startedAt``, because the recorder counts
    /// from the system's uptime: a clock correction mid-hike moves the two
    /// dates apart and leaves this where it was. Read through
    /// ``recordedSeconds``.
    public var elapsedSeconds: TimeInterval?
    public var polyline: [SharedTrailSnapshot.CodableCoordinate]
    /// The indices into ``polyline`` of the points a pause arrives at, in
    /// order, as in ``SharedTrailSnapshot/pauseIndices``. `nil` for a
    /// recording not paused yet.
    ///
    /// Optional so that a payload written before the field existed still
    /// decodes: the widget reads what the last launch left in the App Group
    /// until the app writes again.
    public var pauseIndices: [Int]? // swiftlint:disable:this discouraged_optional_collection
    public var isCapturingFixes: Bool
    public var updatedAt: Date

    public init(
        sessionID: UUID,
        startedAt: Date,
        distanceMeters: Double,
        pointCount: Int,
        polyline: [SharedTrailSnapshot.CodableCoordinate],
        pauseIndices: [Int]? = nil, // swiftlint:disable:this discouraged_optional_collection
        elevationGainMeters: Double? = nil,
        averageSpeedMetersPerSecond: Double? = nil,
        elapsedSeconds: TimeInterval? = nil,
        isCapturingFixes: Bool = true,
        updatedAt: Date = .now
    ) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.distanceMeters = distanceMeters
        self.pointCount = pointCount
        self.elevationGainMeters = elevationGainMeters
        self.averageSpeedMetersPerSecond = averageSpeedMetersPerSecond
        self.elapsedSeconds = elapsedSeconds
        self.polyline = polyline
        self.pauseIndices = pauseIndices
        self.isCapturingFixes = isCapturingFixes
        self.updatedAt = updatedAt
        schemaVersion = Self.currentSchemaVersion
    }

    /// How long the recording had been running when this was written:
    /// ``elapsedSeconds``, or the time between the two dates from a writer
    /// that sent none.
    public var recordedSeconds: TimeInterval {
        max(0, elapsedSeconds ?? updatedAt.timeIntervalSince(startedAt))
    }

    /// Where a clock that reads ``recordedSeconds`` at ``updatedAt`` started
    /// from, so a view can tick it on by itself between two writes.
    public var clockStart: Date {
        updatedAt.addingTimeInterval(-recordedSeconds)
    }
}
