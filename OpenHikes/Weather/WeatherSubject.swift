//
//  WeatherSubject.swift
//  OpenHikes
//
//  What the weather badge is about: the place the hiker is looking at, which
//  is not always where the phone is.
//
//  ``WeatherFocus`` holds one subject at a time, and these set it:
//
//  - the recorder, when a recording becomes active (``WeatherFocusModifier``)
//  - hike selection (the same)
//  - search, when a result zooms the map
//  - the map's location button, when the map turns to follow the hiker
//

import CoreLocation
import Foundation

/// The place a reading belongs to. Everything but ``me`` has a name, for the
/// detail sheet to say where its forecast is for.
nonisolated enum WeatherSubject: Equatable, Sendable {
    /// Wherever the hiker is.
    case me(CLLocationCoordinate2D)
    case place(CLLocationCoordinate2D, name: String)
    /// A selected hike's route. The coordinate begins at the route's middle
    /// and follows the hiker once they are near it
    /// (``WeatherFocus/hikerMoved(to:)``).
    case trail(CLLocationCoordinate2D, hikeID: UUID, name: String)

    /// The subject a selected route implies, or `nil` for a hike with no line.
    /// At the route's middle and not its start, because a long trail's
    /// trailhead can be in another valley.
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

    /// The name the sheet and a stored reading use, or `nil` for *here*.
    var placeName: String? {
        switch self {
        case .me: nil
        case .place(_, let name): name
        case .trail(_, _, let name): name
        }
    }

    /// What ``WeatherRequestState`` keys its freshness and backoff on.
    ///
    /// Without the coordinate for the hiker and for a trail, which move and
    /// stay the same subject. A searched place does not move, and its
    /// coordinate tells apart two of one name.
    var key: String {
        switch self {
        case .me: "me"
        case let .place(coordinate, name): "place:\(coordinate.latitude):\(coordinate.longitude):\(name)"
        case .trail(_, let hikeID, _): "trail:\(hikeID.uuidString)"
        }
    }

    /// The subject moved to `coordinate`, its ``key`` unchanged unless it is a
    /// searched place.
    func moved(to coordinate: CLLocationCoordinate2D) -> Self {
        switch self {
        case .me: .me(coordinate)
        case .place(_, let name): .place(coordinate, name: name)
        case let .trail(_, hikeID, name): .trail(coordinate, hikeID: hikeID, name: name)
        }
    }

    /// Written out because `CLLocationCoordinate2D` is not `Equatable`.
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

/// Which subject the badge is about, and who may change it.
///
/// **An active recording owns the subject**: a search or a selection then
/// changes the map and leaves the badge alone, because a hiker out walking who
/// glances at it is asking about the weather they stand in. Otherwise the
/// newest explicit focus wins.
///
/// Stopping a recording lifts the pin and keeps the subject, so the badge is
/// not blanked as the hiker looks at it.
@Observable
final class WeatherFocus {
    nonisolated deinit { /* intentionally empty */ }

    /// How near a trail's coordinate the hiker has to be for the subject to
    /// follow them. Within 25 km the forecast is much the same, and nobody
    /// browsing a trail in another country is that near. A distance and not a
    /// match against the route, which is ``TrailWalkSession``'s to do.
    nonisolated static let trailFollowRadius: CLLocationDistance = 25_000

    private(set) var subject: WeatherSubject?

    /// True while a recording owns ``subject``.
    private(set) var isPinnedToHiker = false

    @ObservationIgnored private let hikerAsks = EventFeed<String>()

    init(subject: WeatherSubject? = nil) {
        self.subject = subject
    }

    /// A recording became active: the badge is about the hiker until it ends.
    func pinToHiker(at coordinate: CLLocationCoordinate2D?) {
        isPinnedToHiker = true
        // Ownership cannot wait for a fix, so a previous place is dropped
        // until one supplies the hiker's position.
        subject = coordinate.map { .me($0) }
    }

    func unpinFromHiker() {
        isPinnedToHiker = false
    }

    /// An explicit focus, from a search or a hike's selection. Ignored while a
    /// recording holds the pin.
    func focus(on subject: WeatherSubject) {
        guard !isPinnedToHiker else { return }
        setSubject(subject)
    }

    /// Makes the hiker the subject when nothing else has claimed it. Without
    /// it, a launch that restores no selection would leave the badge on the
    /// stored reading, growing older.
    func defaultToHiker(at coordinate: CLLocationCoordinate2D) {
        guard subject == nil else { return }
        setSubject(.me(coordinate))
    }

    /// A new position for the hiker, from ``LocationManager/lastMove``. Moves
    /// `me`, and a `trail` within ``trailFollowRadius``, but never a searched
    /// place.
    ///
    /// Returns whether the subject changed, so that a move that is not its own
    /// cannot earn it the poll's shorter request floor.
    @discardableResult func hikerMoved(to coordinate: CLLocationCoordinate2D) -> Bool {
        guard let next = subject(following: coordinate) else { return false }
        let previous = subject
        setSubject(next)
        return subject != previous
    }

    /// The hiker asked where they are: the map turned to follow them.
    ///
    /// An explicit focus, so it takes the badge from a search or a far trail.
    /// A subject that follows the hiker already stays what it is, so the trail
    /// they are out on keeps the badge.
    ///
    /// Most presses change nothing, and ``subjects`` is silent then.
    /// ``asks()`` is not, because an ask is owed a newer reading than a focus
    /// is (``WeatherRequestReason/asked``).
    func focusOnHiker(at coordinate: CLLocationCoordinate2D) {
        let asked = subject(following: coordinate) ?? .me(coordinate)
        setSubject(asked)
        hikerAsks.send(asked.key)
    }

    /// Each ``focusOnHiker(at:)`` from now on, as the ``WeatherSubject/key``
    /// it was about. The poll hears it a turn later, when a search or a
    /// selection can have taken the badge, and that subject did not ask.
    func asks() -> AsyncStream<String> {
        hikerAsks.events(bufferingPolicy: .bufferingNewest(1))
    }

    /// What the subject is with the hiker at `coordinate`, or `nil` when it is
    /// not about them.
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

    /// The subject, for the poll loop to wake on.
    ///
    /// Said again when a recording takes the pin or gives it up. A launch
    /// nobody has focused has no subject, and neither has a recording begun
    /// there before any fix, but only the second has dropped what the badge
    /// was drawing.
    var subjects: some AsyncSequence<WeatherSubject?, Never> & Sendable {
        observedValues {
            _ = self.isPinnedToHiker
            return self.subject
        }
    }

    /// Assigns only on a real change, so that the poll is not woken for
    /// nothing.
    private func setSubject(_ next: WeatherSubject) {
        guard subject != next else { return }
        subject = next
    }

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
