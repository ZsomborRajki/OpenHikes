//
//  WatchTrailPackage.swift
//  OpenHikesShared
//
//  The trail as a watch needs it: a line to draw, a length to measure against
//  and enough points to say how far off it somebody is standing.
//
//  ## Why this is not `SharedTrailSnapshot`
//
//  They answer different questions. A snapshot is what the *phone* has already
//  worked out — it carries a `liveFix` the phone matched, a `walk` the phone
//  accrued, and a polyline decimated to 180 points because a widget is a few
//  hundred pixels wide and nothing downstream ever matches against it.
//
//  A watch matches for itself. It is a separate device on the other side of a
//  Bluetooth link, out of reach of `RouteProfile`, `TrailMatcher` and the App
//  Group all three, so the geometry it is handed is the input to its own
//  arithmetic rather than a picture of somebody else's. At 180 points a 20 km
//  trail has a 110 m stride between them, and an off-route reading taken
//  against that line is noise next to the 75 m threshold it would be compared
//  with. Hence ``pointBudget``, which is an order of magnitude larger, and
//  hence the elevation per point: the watch says what height the *trail* is at
//  the hiker's position, the same figure `SharedTrailSnapshot.LiveFix` carries
//  and for the same reason — GPS vertical noise is not a trail's elevation.
//
//  Reusing the snapshot would have meant growing it for a consumer the widget
//  does not have, on the one payload in this package that is already shipped
//  and versioned. The two are cheap and separate instead, which is the
//  argument `SharedRecordingSnapshot`'s header already makes for itself.
//
//  ## Size
//
//  Arithmetic rather than measurement: a point encodes as roughly 70 bytes of
//  JSON with an elevation, so a full ``pointBudget`` trail is around 55 KB.
//  That is inside what `WCSession.transferUserInfo` will queue happily and is
//  why the budget is 800 rather than the whole route — a recorded walk can
//  carry tens of thousands of points, and none of them would be drawn. The
//  ends of the pauses that cross come out of the same 800, never on top of it
//  (`WatchTrailPackage+Budget.swift`). The junctions are some 90 bytes each,
//  so a full ``junctionBudget`` adds about 26 KB more, and a day's few dozen
//  a few kilobytes.
//

import Foundation

/// One point of the trail line, as the watch draws and matches against it.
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

    /// The drawing-side spelling of the same place, so a package can be handed
    /// straight to ``TrailGlyphView`` without a second coordinate type.
    public var coordinate: SharedTrailSnapshot.CodableCoordinate {
        SharedTrailSnapshot.CodableCoordinate(latitude: latitude, longitude: longitude)
    }
}

/// A trail the phone has sent to the watch.
public struct WatchTrailPackage: SharedPayload, Equatable {
    public static let currentSchemaVersion = 4

    /// How many points of a route cross to the watch. See this file's header
    /// for why it is not the widget's 180 and not the whole route.
    public static let pointBudget = 800

    /// How many junctions cross. A day's trail through a dense network meets
    /// a few dozen worth a word; this is room for a long one through a park
    /// of paths — see this file's header for what it weighs.
    public static let junctionBudget = 300

    public let schemaVersion: Int

    public var hikeID: UUID
    /// The name the hiker has seen, already resolved — a renamed hike's
    /// `customName` rather than what the GPX called it, the same way
    /// ``SharedHikeSummary`` carries one name.
    public var title: String
    public var tintHex: String
    /// The trail's length on the hiker's own scale — `Hike.distanceMeters`,
    /// not the summed length of the decimated line below.
    ///
    /// The two are different numbers and the difference is the whole reason
    /// this is carried separately: dropping points shortens a line, so a watch
    /// that measured progress against what it was sent would tell a hiker a
    /// trail was shorter than the phone says it is. ``WatchRouteTracker``
    /// measures along the line it has and reports on this scale.
    public var totalDistanceMeters: Double
    public var elevationGainMeters: Double?
    public var elevationLossMeters: Double?
    public var points: [WatchTrailPoint]
    /// The indices into ``points`` of the points a recording resumed on, in
    /// order: the leg *arriving* at each one crosses a pause, the convention
    /// `RouteBoundary` keeps on the phone.
    ///
    /// That leg is a drive or a lift between two recorded pieces, so the watch
    /// gives it no length and never matches a fix onto it — the rule the
    /// phone's `RouteProfile` keeps, and what ``totalDistanceMeters`` already
    /// leaves out (#962) — and its map does not draw it as trail (#997). The
    /// tracker and the map both read it through ``pausedLegs``. The phone
    /// keeps both ends of every paused leg it sends, so a pause is always
    /// exactly one leg of the line here. At most ``pauseBudget`` of them,
    /// whatever the route holds: see ``keptPoints(of:gapMeters:pointBudget:pauseBudget:)``.
    public var pauseIndices: [Int]
    /// Where the trail meets another and what to do there, as
    /// ``WatchRouteTracker`` would read a fix matched there — see
    /// ``WatchRouteTracker/trailDistance(latitude:longitude:onLeg:)`` — so the two
    /// compare directly. Worked out by the phone from
    /// its trail graph, which the watch has no copy of; empty where there was
    /// no graph to read. See ``TrailJunction``.
    public var junctions: [TrailJunction]
    /// The request this answers. A newer request supersedes this answer even
    /// when the phone sends nothing because the watch already has its revision.
    public var requestID: UUID
    /// When the phone read the route this was packaged from. What orders two
    /// copies of one trail that crossed out of order — see
    /// ``WatchTrailSelection/accepts(_:replacing:)``.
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

    /// Whether there is enough here to measure against. One point is a place,
    /// not a line, and every consumer of this type wants a line.
    public var isDrawable: Bool { points.count > 1 }

    /// The trail a map can show a live position on: this one, once it is a
    /// line. What ``WatchFollowClaim`` is told the watch holds, so a package
    /// of one point, whose map draws the waiting view and whose tracker has
    /// nothing to match, starts no feed (issue #1022).
    public var followableHikeID: UUID? { isDrawable ? hikeID : nil }

    /// The line, in the coordinate type the shared drawing code takes.
    public var polyline: [SharedTrailSnapshot.CodableCoordinate] {
        points.map(\.coordinate)
    }

    /// Which version of the trail this is, as a short opaque string.
    ///
    /// Computed from the content rather than carried, so there is nothing to
    /// keep in step: the phone takes it from the package it has just built,
    /// the watch from the one it decoded, and the two agree exactly when the
    /// watch would draw and match the same thing the phone would send. That
    /// holds across the link because `JSONEncoder` writes a `Double` in the
    /// shortest form that reads back to the same bits.
    ///
    /// Everything the watch uses is in it — the line, the heights, the pauses,
    /// the junctions, the name it records under, the tint and the length it
    /// reports progress on — and ``sentAt``, ``requestID`` and ``schemaVersion`` are not,
    /// since a trail packaged twice is the same trail. See ``WatchTrailRequest/heldRevision``
    /// for the one thing it is for.
    public var revision: String {
        var hasher = StableHasher()
        hasher.combine(hikeID)
        hasher.combine(title)
        hasher.combine(tintHex)
        hasher.combine(totalDistanceMeters)
        // A marker byte before each optional, so a missing value and a present
        // one cannot run together into the same stream as the next field.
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
        // The junctions the same way, so a trail graph that learned a new
        // fork sends the watch the trail again.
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

/// The watch asking for one trail's geometry.
///
/// Its own payload rather than a bare `UUID` in the envelope, so the request
/// is versioned like everything else crossing this link and a future field
/// does not need a second message kind — ``heldRevision`` was the first.
public struct WatchTrailRequest: SharedPayload, Equatable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    /// Echoed in the package so an answer to an earlier refresh can be dropped.
    public let id: UUID
    public var hikeID: UUID
    /// The ``WatchTrailPackage/revision`` of the copy the watch already holds
    /// for this hike, or `nil` when it holds none.
    ///
    /// This is what lets the watch ask again for a trail it has. A watch that
    /// never asked kept navigating a route the phone had since edited — across
    /// relaunches too, since the package is persisted. A watch that asked
    /// without saying what it held would be sent the same tens of kilobytes on
    /// every tap. With it, the phone answers only when the trail has changed,
    /// and says nothing otherwise; the copy the watch holds stays usable
    /// throughout, which is what a hiker out of range needs.
    public var heldRevision: String?

    public init(hikeID: UUID, heldRevision: String? = nil) {
        id = UUID()
        self.hikeID = hikeID
        self.heldRevision = heldRevision
        schemaVersion = Self.currentSchemaVersion
    }

    /// A request for `hikeID` from a watch holding `held`, which may be a
    /// different trail — in which case it holds nothing for this one.
    public init(hikeID: UUID, holding held: WatchTrailPackage?) {
        self.init(hikeID: hikeID, heldRevision: held?.hikeID == hikeID ? held?.revision : nil)
    }

    /// Whether sending `package` would tell the watch anything.
    public func needs(_ package: WatchTrailPackage) -> Bool {
        package.revision != heldRevision
    }
}

/// The watch asking for the library, because nothing sent it one.
///
/// The library is pushed as an application context, which is the right
/// transport: one current answer, held by the system, delivered whenever the
/// watch app next runs. What that cannot cover is a watch app installed while
/// the phone app is *already running* — there is no context waiting for a
/// process that did not exist when it was set, and no change coming while the
/// phone sits idle. The watch showed an empty list telling the hiker to open
/// an app that was open, and only a relaunch of the phone fixed it.
///
/// So the watch asks, rather than waiting to be told. Carries nothing but its
/// version: there is one library and the phone knows which.
public struct WatchLibraryRequest: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int

    public init() {
        schemaVersion = Self.currentSchemaVersion
    }
}

/// The hiker's library, as the watch's list of trails to choose from.
///
/// Carries ``SharedHikeSummary`` rows — the same four fields the widget's
/// picker and Siri already read — because a watch list shows exactly what a
/// picker row shows. It is deliberately **not** the routes: see
/// ``SharedHikeCatalog``, whose header makes this argument for the App
/// Group, and which applies with more force over a Bluetooth link.
///
/// Two lists: the newest ``hikeBudget`` hikes, and the ones the hiker sent
/// to the watch from the phone's hike screen whatever their age — see
/// ``WatchSentHikes``.
public struct WatchLibraryDigest: SharedPayload, Equatable {
    public static let currentSchemaVersion = 1

    /// How many trails cross. A watch list is scrolled with a finger on a
    /// 45 mm screen, and a library can hold years of walks; the phone sends
    /// the newest of them, which is the order ``SharedHikeCatalog`` is
    /// already sorted in and the same argument `HikeEntityQuery` makes for its
    /// suggestion limit.
    public static let hikeBudget = 50

    public let schemaVersion: Int
    public var hikes: [SharedHikeSummary]
    public var sentAt: Date
    /// The phone's Auto-Pause switch, which the watch's own recordings
    /// follow, or `nil` from a phone that has not said — see
    /// ``isAutoPauseOn``.
    ///
    /// On the library because the application context is one dictionary
    /// that the next one replaces whole, and the switch is one current
    /// answer, as the list is. An optional key added beside the others, so a
    /// watch a build behind ignores it and a phone a build behind sends none,
    /// and the format's version stays.
    ///
    /// Optional for the reason `HikePhoto.isPlaceOnly` is: the synthesized
    /// decode has no defaults, and a plain `Bool` absent from an older
    /// phone's library would refuse the whole list. Read through
    /// ``isAutoPauseOn``, so no caller handles the third answer itself.
    public var autoPauseEnabled: Bool? // swiftlint:disable:this discouraged_optional_boolean
    /// The phone's junction warnings switch, which the watch's taps follow,
    /// or `nil` from a phone that has not said — see
    /// ``isJunctionWarningsOn``. Here for the reasons ``autoPauseEnabled``
    /// is.
    public var junctionWarningsEnabled: Bool? // swiftlint:disable:this discouraged_optional_boolean
    /// The hikes the hiker sent to the watch from the phone, most recently
    /// sent first, at most ``WatchSentHikes/budget``: listed, and their
    /// trails kept on the watch, whether or not they are among ``hikes``.
    /// The watch keeps a sent trail exactly as long as this lists it — see
    /// ``WatchSentTrailShelf``. Read through ``sent``.
    ///
    /// Optional, and beside the others, for the reasons ``autoPauseEnabled``
    /// is: a phone a build behind sends none, and a watch a build behind
    /// ignores the key. Empty would refuse an older phone's whole library.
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

    /// The switch as the watch reads it: the phone's answer, or the
    /// switch's own default before there is one, which is on, as the
    /// phone's `SettingsDefault.autoPauseEnabled` is.
    public var isAutoPauseOn: Bool { autoPauseEnabled ?? true }

    /// The switch as the watch reads it: the phone's answer, or off before
    /// there is one, as the phone's `SettingsDefault.junctionWarningsEnabled`
    /// is.
    public var isJunctionWarningsOn: Bool { junctionWarningsEnabled ?? false }

    /// The hikes sent to the watch, most recently sent first, or none from a
    /// phone that has not said.
    public var sent: [SharedHikeSummary] { sentHikes ?? [] }

    /// The newest hikes, less the ones listed as sent, which the watch lists
    /// apart, above them: a trail is listed once.
    public var unsentHikes: [SharedHikeSummary] {
        let sentIDs = Set(sent.map(\.id))
        return hikes.filter { !sentIDs.contains($0.id) }
    }

    /// Whether `hikeID` is listed as sent to the watch.
    public func isSent(_ hikeID: UUID) -> Bool {
        sent.contains { $0.id == hikeID }
    }
}
