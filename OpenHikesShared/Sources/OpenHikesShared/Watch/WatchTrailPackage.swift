//
//  WatchTrailPackage.swift
//  OpenHikesShared
//
//  The trail as a watch needs it: a line to draw, a length to measure against
//  and enough points to say how far off it somebody is standing.
//
//  Not `SharedTrailSnapshot`, which is a picture of what the phone already
//  matched, cut to the 180 points a widget draws. The watch matches for itself,
//  and at 180 points a 20 km trail has 110 m between them, more than the 75 m
//  an off-trail reading is judged by. Hence ``pointBudget``, and a height per
//  point: the trail's own, because GPS height is noise.
//
//  `transferUserInfo` refuses a message over 65,536 bytes, compressed. A full
//  ``pointBudget`` is about 38,000 of them, and a full ``junctionBudget`` adds
//  about 9,000, so raised budgets have to fit under the limit together: with
//  300 junctions it is reached near 1,200 points. Measured with macOS 27.3's
//  copy of the framework, on synthetic trails with a height at every point.
//

import Foundation

public struct WatchTrailPoint: Codable, Sendable, Equatable {
    public var latitude: Double
    public var longitude: Double
    /// The trail's own height here, where the route carried one.
    public var elevationMeters: Double?

    public init(latitude: Double, longitude: Double, elevationMeters: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.elevationMeters = elevationMeters
    }
}

/// A trail the phone has sent to the watch.
public struct WatchTrailPackage: SharedPayload, Equatable {
    public static let currentSchemaVersion = 4

    /// How many points of a route cross to the watch.
    public static let pointBudget = 800

    /// How many of a route's pauses cross to the watch. Fifty cost at most a
    /// hundred of the ``pointBudget``'s points, and at most 152 polylines on
    /// the watch's map.
    public static let pauseBudget = 50

    /// How many junctions cross. A day's trail through a dense network meets a
    /// few dozen; this is room for a long one through a park of paths.
    public static let junctionBudget = 300

    public let schemaVersion: Int

    public var hikeID: UUID
    /// The name the hiker has seen, a renamed hike's `customName` included.
    public var title: String
    public var tintHex: String
    /// The trail's length on the hiker's own scale, `Hike.distanceMeters`, not
    /// the length of the line below: dropping points shortens a line.
    /// ``WatchRouteTracker`` measures along the line and reports on this scale.
    public var totalDistanceMeters: Double
    public var elevationGainMeters: Double?
    public var elevationLossMeters: Double?
    public var points: [WatchTrailPoint]
    /// The indices into ``points`` of the points a recording resumed on, in
    /// order: the leg arriving at each one crosses a pause.
    ///
    /// The watch gives that leg no length, never matches a fix onto it and does
    /// not draw it as trail, all through ``pausedLegs``. The phone keeps both
    /// ends of every paused leg it sends, so a pause is always exactly one leg
    /// here. At most ``pauseBudget`` of them.
    public var pauseIndices: [Int]
    /// Where the trail meets another and what to do there, as
    /// ``WatchRouteTracker/trailDistance(latitude:longitude:onLeg:)`` would
    /// read a fix there. Worked out by the phone, whose trail graph the watch
    /// lacks; empty where there was no graph to read.
    public var junctions: [TrailJunction]
    /// The request this answers: see ``WatchTrailSelection``.
    public var requestID: UUID
    /// When the phone read the route this was packaged from, which orders two
    /// copies of one trail that crossed out of order.
    public var sentAt: Date

    public init(
        hikeID: UUID,
        title: String,
        tintHex: String,
        totalDistanceMeters: Double,
        points: [WatchTrailPoint],
        pauseIndices: [Int] = [],
        junctions: [TrailJunction] = [],
        elevationGainMeters: Double? = nil,
        elevationLossMeters: Double? = nil,
        sentAt: Date = .now,
        requestID: UUID = UUID()
    ) {
        self.hikeID = hikeID
        self.title = title
        self.tintHex = tintHex
        self.totalDistanceMeters = totalDistanceMeters
        self.points = points
        self.pauseIndices = pauseIndices
        self.junctions = Array(junctions.prefix(Self.junctionBudget))
        self.elevationGainMeters = elevationGainMeters
        self.elevationLossMeters = elevationLossMeters
        self.sentAt = sentAt
        self.requestID = requestID
        schemaVersion = Self.currentSchemaVersion
    }

    /// Whether there is enough here to measure against: one point is a place.
    public var isDrawable: Bool { points.count > 1 }

    /// The trail a map can show a live position on: what ``WatchFollowClaim``
    /// is told the watch holds, so a package of one point starts no feed.
    public var followableHikeID: UUID? { isDrawable ? hikeID : nil }

    /// Which version of the trail this is, as a short opaque string.
    ///
    /// Computed from the content on both sides, which agree because
    /// `JSONEncoder` writes a `Double` in the shortest form that reads back to
    /// the same bits. Everything the watch uses is in it; ``sentAt``,
    /// ``requestID`` and ``schemaVersion`` are not, since a trail packaged
    /// twice is the same trail.
    public var revision: String {
        var hasher = StableHasher()
        hasher.combine(hikeID)
        hasher.combine(title)
        hasher.combine(tintHex)
        hasher.combine(totalDistanceMeters)
        // A marker byte before each optional, so a missing value and a present
        // one cannot run together with the next field.
        for optional in [elevationGainMeters, elevationLossMeters] {
            hasher.combine(bytes: [optional == nil ? 0 : 1])
            if let optional { hasher.combine(optional) }
        }
        for point in points {
            hasher.combine(point.latitude)
            hasher.combine(point.longitude)
            hasher.combine(bytes: [point.elevationMeters == nil ? 0 : 1])
            if let elevation = point.elevationMeters { hasher.combine(elevation) }
        }
        // A marker and a count, so the pauses cannot run together with the
        // points before them. A `Double` holds any index exactly.
        hasher.combine(bytes: [2])
        hasher.combine(Double(pauseIndices.count))
        for index in pauseIndices { hasher.combine(Double(index)) }
        // So a trail graph that learned a new fork sends the watch the trail
        // again.
        hasher.combine(bytes: [3])
        hasher.combine(Double(junctions.count))
        for junction in junctions {
            hasher.combine(junction.distanceMeters)
            for maneuver in [junction.towardsEnd, junction.towardsStart] {
                hasher.combine(bytes: Array((maneuver?.rawValue ?? "-").utf8) + [0])
            }
        }
        return String(hasher.value, radix: 36)
    }
}

public struct WatchTrailRequest: SharedPayload, Equatable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    /// Echoed in the package, so an answer to an earlier request can be
    /// dropped.
    public let id: UUID
    public var hikeID: UUID
    /// The ``WatchTrailPackage/revision`` of the copy the watch already holds
    /// for this hike, or `nil` when it holds none. With it the watch can ask on
    /// every tap, and be sent the trail only when it has changed.
    public var heldRevision: String?

    public init(hikeID: UUID, heldRevision: String? = nil) {
        id = UUID()
        self.hikeID = hikeID
        self.heldRevision = heldRevision
        schemaVersion = Self.currentSchemaVersion
    }

    /// A request for `hikeID` from a watch holding `held`, which may be a
    /// different trail.
    public init(hikeID: UUID, holding held: WatchTrailPackage?) {
        self.init(hikeID: hikeID, heldRevision: held?.hikeID == hikeID ? held?.revision : nil)
    }

    /// Asked on the main actor, and a revision hashes every point.
    public func needs(_ package: WatchTrailPackage) -> Bool {
        heldRevision == nil || package.revision != heldRevision
    }
}

/// The watch asking for the library, because nothing sent it one. The push, an
/// application context, misses a watch app installed while the phone app is
/// already running: no context is waiting for it and no change is coming.
public struct WatchLibraryRequest: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int

    public init() {
        schemaVersion = Self.currentSchemaVersion
    }
}

/// The hiker's library, as the watch's list of trails to choose from: the
/// newest ``hikeBudget`` hikes, and the ones sent to the watch whatever their
/// age. Rows only, never the routes.
public struct WatchLibraryDigest: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    /// How many trails cross: the newest, for a list scrolled with a finger on
    /// a 45 mm screen.
    public static let hikeBudget = 50

    public let schemaVersion: Int
    public var hikes: [SharedHikeSummary]
    public var sentAt: Date
    /// The phone's Auto-Pause switch, which the watch's own recordings follow,
    /// or `nil` from a phone that has not said. Read through ``isAutoPauseOn``.
    ///
    /// On the library because the next application context replaces the last
    /// one whole. Optional because the synthesized decode has no defaults: a
    /// plain `Bool` missing from an older phone's library would refuse the
    /// whole list. An older watch ignores the key, so the format's version
    /// stays.
    public var autoPauseEnabled: Bool? // swiftlint:disable:this discouraged_optional_boolean
    /// The phone's junction warnings switch, or `nil` from a phone that has not
    /// said. Optional and here for the reasons ``autoPauseEnabled`` is.
    public var junctionWarningsEnabled: Bool? // swiftlint:disable:this discouraged_optional_boolean
    /// The hikes the hiker sent to the watch, most recently sent first, whether
    /// or not they are among ``hikes``. `nil` from an older phone, and optional
    /// for the reasons ``autoPauseEnabled`` is. Read through ``sent``.
    public var sentHikes: [SharedHikeSummary]? // swiftlint:disable:this discouraged_optional_collection

    public init(
        hikes: [SharedHikeSummary],
        sentAt: Date = .now,
        autoPauseEnabled: Bool? = nil, // swiftlint:disable:this discouraged_optional_boolean
        junctionWarningsEnabled: Bool? = nil, // swiftlint:disable:this discouraged_optional_boolean
        sentHikes: [SharedHikeSummary]? = nil // swiftlint:disable:this discouraged_optional_collection
    ) {
        self.hikes = hikes
        self.sentAt = sentAt
        self.autoPauseEnabled = autoPauseEnabled
        self.junctionWarningsEnabled = junctionWarningsEnabled
        self.sentHikes = sentHikes
        schemaVersion = Self.currentSchemaVersion
    }

    public static let empty = Self(hikes: [], sentAt: .distantPast)

    /// The switch as the watch reads it. On before the phone has said, as the
    /// phone's `SettingsSwitch.autoPause` is.
    public var isAutoPauseOn: Bool { autoPauseEnabled ?? true }

    /// The switch as the watch reads it. Off before the phone has said, as the
    /// phone's `SettingsSwitch.junctionWarnings` is.
    public var isJunctionWarningsOn: Bool { junctionWarningsEnabled ?? false }

    /// The hikes sent to the watch, or none from a phone that has not said.
    public var sent: [SharedHikeSummary] { sentHikes ?? [] }

    /// The newest hikes, less the ones listed as sent, which the watch lists
    /// apart.
    public var unsentHikes: [SharedHikeSummary] {
        let sentIDs = Set(sent.map(\.id))
        return hikes.filter { !sentIDs.contains($0.id) }
    }

    public func isSent(_ hikeID: UUID) -> Bool {
        sent.contains { $0.id == hikeID }
    }
}
