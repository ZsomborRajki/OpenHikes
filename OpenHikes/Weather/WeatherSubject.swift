//
//  WeatherSubject.swift
//  OpenHikes
//
//  What the weather badge is *about*.
//
//  The badge used to be about wherever the phone was, derived from the fix
//  stream and nothing else, which made it a reading nobody had asked for: a
//  hiker who searched Budapest and zoomed the map there still saw the
//  temperature outside their own window, and a hiker who opened an imported
//  trail saw the same. The forecast a person wants is the forecast for the
//  place they are looking at, and "the place they are looking at" is a thing
//  the app already knows at three specific moments — it just never wrote it
//  down.
//
//  So this is the written-down version. ``WeatherFocus`` holds one subject at
//  a time and four call sites set it:
//
//  - the recorder, when a recording becomes active (`OpenHikesView`)
//  - hike selection, when a route is drawn and the map fits to it
//  - search, when `MKLocalSearch` resolves and the map zooms to a region
//  - the map's location button, when the map turns to follow the hiker
//
//  Everything downstream — when to spend a WeatherKit request, what the badge
//  draws, what its VoiceOver value says — is a function of the subject rather
//  than of the sensor. See ``WeatherRequestState`` for the first and
//  ``WeatherBadge`` for the others.
//

import CoreLocation
import Foundation

/// The place the badge's reading belongs to.
///
/// Carries a name for everything except ``me``, because the detail sheet must
/// identify a forecast for somewhere other than here. The compact badge names
/// searched places only; selected hike titles stay in the detail sheet.
nonisolated enum WeatherSubject: Equatable, Sendable {
    /// Wherever the hiker is. Owned by the recorder while a recording is
    /// active, and left in place afterwards so stopping a recording doesn't
    /// blank the badge.
    case me(CLLocationCoordinate2D)
    /// A resolved search result.
    case place(CLLocationCoordinate2D, name: String)
    /// A selected hike's route. The coordinate starts at the route's anchor
    /// and follows the hiker once they are actually in its area — see
    /// ``WeatherFocus/hikerMoved(to:)``.
    case trail(CLLocationCoordinate2D, hikeID: UUID, name: String)

    /// The subject a selected route implies, or `nil` for a hike with no
    /// geometry to be about.
    ///
    /// The anchor is the route's midpoint rather than its start: a hiker who
    /// has opened a trail is asking about the trail, and on a long one the
    /// trailhead can be a different valley from the middle of it.
    static func trail(
        id: UUID,
        name: String,
        along coordinates: [CLLocationCoordinate2D]
    ) -> Self? {
        guard !coordinates.isEmpty else { return nil }
        return .trail(coordinates[coordinates.count / 2], hikeID: id, name: name)
    }

    var coordinate: CLLocationCoordinate2D {
        switch self {
        case .me(let coordinate): coordinate
        case .place(let coordinate, _): coordinate
        case .trail(let coordinate, _, _): coordinate
        }
    }

    /// The name the detail sheet and persisted reading use, or `nil` for a
    /// reading that is simply "here".
    var placeName: String? {
        switch self {
        case .me: nil
        case .place(_, let name): name
        case .trail(_, _, let name): name
        }
    }

    /// The identity ``WeatherRequestState`` keys its freshness and backoff on.
    ///
    /// Independent of the coordinate for moving subjects: `me` is one subject whose
    /// position changes, not a new subject every time the hiker moves, and a
    /// trail re-selected after a detour is the same trail. This is what
    /// replaced the old ~1.1 km lat/lon grid, whose keys changed underneath a
    /// stationary hiker often enough to need an eight-bucket LRU to absorb
    /// the oscillation. A searched place is fixed, so its coordinate distinguishes
    /// cities or business branches that share a display name.
    var key: String {
        switch self {
        case .me: "me"
        case let .place(coordinate, name): "place:\(coordinate.latitude):\(coordinate.longitude):\(name)"
        case .trail(_, let hikeID, _): "trail:\(hikeID.uuidString)"
        }
    }

    /// The subject moved to `coordinate`. Hiker and trail identities stay stable.
    func moved(to coordinate: CLLocationCoordinate2D) -> Self {
        switch self {
        case .me: .me(coordinate)
        case .place(_, let name): .place(coordinate, name: name)
        case let .trail(_, hikeID, name): .trail(coordinate, hikeID: hikeID, name: name)
        }
    }

    /// `CLLocationCoordinate2D` is not `Equatable`, so this spells the
    /// comparison out rather than leaving the compiler to synthesize one it
    /// cannot.
    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.me(lhs), .me(rhs)):
            lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
        case let (.place(lhs, lhsName), .place(rhs, rhsName)):
            lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude && lhsName == rhsName
        case let (.trail(lhs, lhsID, lhsName), .trail(rhs, rhsID, rhsName)):
            lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
                && lhsID == rhsID && lhsName == rhsName
        default:
            false
        }
    }
}

/// How ``WeatherReadingStore`` keeps a subject. Written out because
/// `CLLocationCoordinate2D` is not `Codable`, and because a coordinate that is
/// not a place on Earth is refused rather than restored.
nonisolated extension WeatherSubject: Codable {
    private enum CodingKeys: String, CodingKey {
        case hikeID = "hikeID"
        case kind = "kind"
        case latitude = "latitude"
        case longitude = "longitude"
        case name = "name"
    }

    private enum Kind: String, Codable {
        case me = "me"
        case place = "place"
        case trail = "trail"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let coordinate = CLLocationCoordinate2D(
            latitude: try container.decode(Double.self, forKey: .latitude),
            longitude: try container.decode(Double.self, forKey: .longitude)
        )
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            throw CocoaError(.coderInvalidValue)
        }
        switch try container.decode(Kind.self, forKey: .kind) {
        case .me:
            self = .me(coordinate)
        case .place:
            self = .place(coordinate, name: try container.decode(String.self, forKey: .name))
        case .trail:
            self = .trail(
                coordinate,
                hikeID: try container.decode(UUID.self, forKey: .hikeID),
                name: try container.decode(String.self, forKey: .name)
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(coordinate.latitude, forKey: .latitude)
        try container.encode(coordinate.longitude, forKey: .longitude)
        try container.encodeIfPresent(placeName, forKey: .name)
        switch self {
        case .me:
            try container.encode(Kind.me, forKey: .kind)
        case .place:
            try container.encode(Kind.place, forKey: .kind)
        case .trail(_, let hikeID, _):
            try container.encode(Kind.trail, forKey: .kind)
            try container.encode(hikeID, forKey: .hikeID)
        }
    }
}

/// Which subject the badge is currently about, and who is allowed to change it.
///
/// The precedence is one rule: **an active recording owns the subject.** While
/// it does, a search or a hike selection changes the map and leaves the badge
/// alone, because a hiker glancing at a badge mid-hike is asking about the
/// weather they are standing in and nothing else should be able to answer that
/// question for them. Everywhere else, the most recent explicit focus wins.
///
/// Stopping a recording releases the pin but keeps the subject. Clearing it
/// would blank the badge at the exact moment a hiker is most likely to look
/// at it, and "here" remains a perfectly good answer once the recording has
/// ended.
@Observable
final class WeatherFocus {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// How near a trail's anchor a hiker has to be for the subject to follow
    /// them along it rather than stay pinned to where the route starts.
    ///
    /// A region test, not a route match: this asks "are they out on this
    /// trail's hillside", and a hiker anywhere inside this radius shares the
    /// trail's weather closely enough that either coordinate would give the
    /// same forecast — moving to theirs is simply the more honest of two
    /// equivalent answers. Getting it wrong in the other direction is what
    /// matters, and 25 km is far outside anywhere a person could be while
    /// browsing a trail in another country.
    ///
    /// Deliberately not the route geometry. Matching a fix against the
    /// polyline is a real question with a real answer — ``TrailWalkSession``
    /// asks it — but it is the wrong question here, and asking it would put
    /// route matching underneath the weather badge.
    nonisolated static let trailFollowRadius: CLLocationDistance = 25_000

    private(set) var subject: WeatherSubject?

    /// True while a recording owns ``subject``. Search and selection are
    /// no-ops until it clears.
    private(set) var isPinnedToHiker = false

    /// Where ``focusOnHiker(at:)`` says what it was called about — see
    /// ``asks()``.
    @ObservationIgnored private let hikerAsks = EventFeed<String>()

    init(subject: WeatherSubject? = nil) {
        self.subject = subject
    }

    /// A recording became active: the badge is about the hiker from here
    /// until it ends.
    func pinToHiker(at coordinate: CLLocationCoordinate2D?) {
        isPinnedToHiker = true
        // Ownership cannot wait for a fix. Drop a previous place's subject
        // until the next move can supply the hiker's position.
        subject = coordinate.map { .me($0) }
    }

    /// The recording ended. The pin lifts; the subject stays where it is.
    func unpinFromHiker() {
        isPinnedToHiker = false
    }

    /// An explicit focus from search or hike selection.
    ///
    /// Ignored outright while a recording holds the pin — see the type's own
    /// note on precedence.
    func focus(on subject: WeatherSubject) {
        guard !isPinnedToHiker else { return }
        setSubject(subject)
    }

    /// Makes the hiker the subject when nothing else has claimed it.
    ///
    /// The honest default: with no recording running, no trail selected and no
    /// search resolved, the place the badge is about is here. Without this a
    /// launch that restores no selection has no subject at all, and the badge
    /// would sit on whatever was persisted from the last session — getting
    /// older — until the user happened to do one of the three things that sets
    /// a subject explicitly.
    func defaultToHiker(at coordinate: CLLocationCoordinate2D) {
        guard subject == nil else { return }
        setSubject(.me(coordinate))
    }

    /// A new position for the hiker, from ``LocationManager/lastMove``.
    ///
    /// Moves the subject only when the subject is about the hiker: `me`
    /// always, a `trail` when they are inside ``trailFollowRadius`` of it, and
    /// a searched `place` never — someone reading Budapest's forecast from
    /// Vienna does not want it to become Vienna's because they walked to the
    /// shops.
    ///
    /// Returns whether the subject changed, so irrelevant movement cannot
    /// receive the poll loop's shorter request floor.
    @discardableResult func hikerMoved(to coordinate: CLLocationCoordinate2D) -> Bool {
        guard let next = subject(following: coordinate) else { return false }
        let previous = subject
        setSubject(next)
        return subject != previous
    }

    /// The hiker asked where they are: the map turned to follow them, at its
    /// location button or because a recording's screen asked it to.
    ///
    /// An explicit focus, as a search or a selection is, so it takes the
    /// badge from either: a hiker reading about a trail in another country
    /// who asks for here is asking about here. A subject that follows the
    /// hiker already is brought to where they stand and stays what it is —
    /// the trail they are out on keeps the badge, as it does when they move.
    ///
    /// **And an ask, heard even when it changes nothing.** Most presses find
    /// the subject already the hiker, standing where they stood, and
    /// ``subjects`` says nothing then. ``asks()`` does, so the poll can
    /// answer with a newer reading than a focus alone is owed — see
    /// ``WeatherRequestReason/asked``.
    func focusOnHiker(at coordinate: CLLocationCoordinate2D) {
        let asked = subject(following: coordinate) ?? .me(coordinate)
        setSubject(asked)
        hikerAsks.send(asked.key)
    }

    /// Each ``focusOnHiker(at:)`` from now on, for the poll loop to wake on,
    /// as the ``WeatherSubject/key`` of the subject it was about. A burst of
    /// them is heard as one, the newest.
    ///
    /// The key, because the poll hears an ask a turn after it was made, and
    /// a search or a selection can have taken the badge by then. That
    /// subject did not ask, and is owed a focus's floor rather than an
    /// ask's.
    func asks() -> AsyncStream<String> {
        hikerAsks.events(bufferingPolicy: .bufferingNewest(1))
    }

    /// What the subject is with the hiker at `coordinate`, or `nil` when it
    /// is not about them: a searched place, or a trail they are nowhere near.
    private func subject(following coordinate: CLLocationCoordinate2D) -> WeatherSubject? {
        guard !isPinnedToHiker, let subject else { return .me(coordinate) }
        switch subject {
        case .me:
            return .me(coordinate)
        case .trail(let anchor, _, _):
            guard Self.distance(from: anchor, to: coordinate) <= Self.trailFollowRadius else { return nil }
            return subject.moved(to: coordinate)
        case .place:
            return nil
        }
    }

    /// The subject as an async sequence, for the poll loop to wake on.
    ///
    /// Same shape as ``LocationManager/fixes``, and for the same reason: the
    /// loop should wake when the answer changes rather than ask on a timer.
    ///
    /// **Said again when a recording takes the pin or gives it up.** The pin
    /// changes what an empty subject means and leaves the subject as it was:
    /// a launch nobody has focused has no subject, and a recording that
    /// begins there before any fix still has none, but has now dropped
    /// whatever the badge was drawing. The poll clears the badge for the
    /// second and not the first, so it has to hear the pin.
    var subjects: some AsyncSequence<WeatherSubject?, Never> & Sendable {
        observedValues {
            _ = self.isPinnedToHiker
            return self.subject
        }
    }

    /// Assigns only on a real change, so a repeated fix or a re-selection of
    /// the hike already showing doesn't wake the poll loop to conclude it has
    /// nothing to do.
    private func setSubject(_ next: WeatherSubject) {
        guard subject != next else { return }
        subject = next
    }

    /// Straight-line distance, which the follow radius is measured in — here
    /// and in ``WeatherSubject/isAbout(walkOn:at:)``.
    nonisolated static func distance(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) -> CLLocationDistance {
        CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(
                from: CLLocation(latitude: destination.latitude, longitude: destination.longitude)
            )
    }
}
