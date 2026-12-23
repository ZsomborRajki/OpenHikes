//
//  WatchRecordedWalk.swift
//  OpenHikesShared
//
//  A walk the watch recorded on its own, on its way to becoming a `Hike`.
//
//  One recording has one owner: the device that started it. A walk crosses
//  once, when the hiker stops, and there is no payload for one in progress.
//  Streaming it would let two devices answer "is a hike being recorded?", and
//  the phone's `HikeRecorder` has to be the single authority the widget, the
//  Live Activity and the recording screen read. The phone is never told of a
//  watch recording; a finished one arrives like an imported GPX file.
//
//  Every accepted fix crosses, so the phone can rebuild the walk from its
//  track. The watch's own totals cross too, because they are what the hiker was
//  shown; `WatchWalkImport` reconciles the two.
//

import Foundation

/// One accepted fix from a watch recording.
public struct WatchRecordedFix: Codable, Sendable, Equatable {
    public var latitude: Double
    public var longitude: Double
    public var elevationMeters: Double?
    public var timestamp: Date
    public var horizontalAccuracy: Double
    /// Whether the stretch leading to this fix is a pause, as the phone's
    /// `RouteBoundary` describes the stretch before the point that carries it.
    public var resumesAfterPause: Bool

    public init(
        latitude: Double,
        longitude: Double,
        timestamp: Date,
        horizontalAccuracy: Double,
        elevationMeters: Double? = nil,
        resumesAfterPause: Bool = false
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.horizontalAccuracy = horizontalAccuracy
        self.elevationMeters = elevationMeters
        self.resumesAfterPause = resumesAfterPause
    }
}

public struct WatchRecordedWalk: SharedPayload, Equatable, Identifiable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int

    /// Stable for the life of the recording and reused on every retry, which is
    /// how `WatchWalkImport` recognizes a walk that arrives twice.
    public var sessionID: UUID
    /// The trail being followed while recording, if any, so the phone can name
    /// the walk after it. It does not make this a `HikeWalk` along that trail:
    /// coverage is a figure only the phone's matcher can produce.
    public var trailHikeID: UUID?
    /// The followed trail's name, or `nil` for a free recording, which the
    /// phone names.
    public var title: String?
    public var startedAt: Date
    public var endedAt: Date
    /// The watch's own running total, the figure the hiker watched.
    public var distanceMeters: Double
    /// The walk's clock with its pauses taken out.
    public var activeSeconds: TimeInterval
    public var elevationGainMeters: Double?
    public var elevationLossMeters: Double?
    public var fixes: [WatchRecordedFix]

    public var id: UUID { sessionID }

    public init(
        sessionID: UUID,
        startedAt: Date,
        endedAt: Date,
        distanceMeters: Double,
        activeSeconds: TimeInterval,
        fixes: [WatchRecordedFix],
        trailHikeID: UUID? = nil,
        title: String? = nil,
        elevationGainMeters: Double? = nil,
        elevationLossMeters: Double? = nil
    ) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.distanceMeters = distanceMeters
        self.activeSeconds = activeSeconds
        self.fixes = fixes
        self.trailHikeID = trailHikeID
        self.title = title
        self.elevationGainMeters = elevationGainMeters
        self.elevationLossMeters = elevationLossMeters
        schemaVersion = Self.currentSchemaVersion
    }

    /// Whether a leg of it was walked. One fix is a place, and so are two with
    /// a pause between them: either would be saved as a hike with no line. The
    /// watch discards such a recording, where the hiker can still be told.
    public var isWorthKeeping: Bool {
        TrailRuns.hasWalkedLeg(arrivingAcrossPause: fixes.lazy.map(\.resumesAfterPause))
    }
}

/// The phone confirming it has the walk, so the watch can stop holding it. It
/// names the walk, because the queue can hold several and transfers do not come
/// back in the order they were sent.
public struct WatchWalkReceipt: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public var sessionID: UUID

    public init(sessionID: UUID) {
        self.sessionID = sessionID
        schemaVersion = Self.currentSchemaVersion
    }
}
