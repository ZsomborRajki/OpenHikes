//
//  HikePlaceRows.swift
//  OpenHikes
//
//  A hike's places in the order they are met along its line, measured once per
//  line and kept. ``Hike/orderedPlaces`` projects every place onto every
//  segment, and a body that read it would do so at every pass.
//
//  - **What empties it.** The anchors are kept per hike against its route, and
//    per place against its id and coordinate. An edited or synced route
//    measures every place again, and a place added or moved measures that place
//    alone. A new name, note, kind or photograph measures nothing.
//  - **Comparing the route is cheap.** SwiftData hands back the same array
//    storage while the column is unchanged, and `Array`'s `==` answers on that
//    identity first.
//  - **An unanchored place is remembered too.** A line with no walked leg gives
//    a place no anchor. Asked again at every read, each answer would bump
//    ``HikePlaceRows/revision`` and wake the read that asks the next.
//  - **Past ``HikePlaceRows/synchronousBudget`` the measuring leaves the main
//    actor.** The rows read meanwhile carry what is known: an unmeasured place
//    sorts last with no distance. ``HikePlaceRows/revision`` is the one
//    observed property, so a screen redraws once, when the answer lands.
//

import Foundation
import Observation
import OpenHikesData
import OrderedCollections

@Observable
final class HikePlaceRows {
    /// Where each of the places sits along the route:
    /// ``TrailPlaceOrder/anchors(of:along:)`` outside a test.
    typealias Measure = @Sendable ([TrailPlace], [RouteCoordinate]) -> [UUID: TrailPlaceAnchor]

    /// How many projections, segments times places, are measured inside the
    /// read that needs them: one place on a ten-thousand-point line, about six
    /// milliseconds in a Debug build on the simulator. Forty places on a day's
    /// recording took over a hundred and fifty.
    static let synchronousBudget = 10_000

    /// How many hikes' anchors are kept. Bounded, because each holds on to its
    /// route.
    static let keptHikes = 8

    /// Bumped when anchors measured off the main actor land.
    private(set) var revision = 0

    /// Each owner's anchors, least recently read first.
    @ObservationIgnored private var measured: OrderedDictionary<UUID, Measured> = [:]
    /// What is being measured off the main actor, per owner, so a read while it
    /// is out does not ask again.
    @ObservationIgnored private var inFlight: [UUID: Request] = [:]
    @ObservationIgnored private let budget: Int
    @ObservationIgnored private let measure: Measure

    init(
        budget: Int = HikePlaceRows.synchronousBudget,
        measure: @escaping Measure = { places, route in TrailPlaceOrder.anchors(of: places, along: route) }
    ) {
        self.budget = budget
        self.measure = measure
    }

    /// `hike`'s places in the order they are met along its route.
    ///
    /// For a recording's screens, whose draft has no line until Stop. Anywhere
    /// else, reading the column decodes it on the main actor: use
    /// ``Hike/orderedPlaces(on:preparedBy:)``. Empty for a hike that has been
    /// deleted or detached, before the route is read, which would trap.
    func rows(of hike: Hike) -> [TrailPlaceRow] {
        guard hike.isAttached else { return [] }
        return rows(of: hike.places, along: hike.route, for: hike.id)
    }

    /// `places` in the order they are met along `route`, reusing the anchors
    /// kept for `owner`.
    func rows(of places: [TrailPlace], along route: [RouteCoordinate], for owner: UUID) -> [TrailPlaceRow] {
        TrailPlaceOrder.ordered(places, anchors: anchors(of: places, along: route, for: owner))
    }

    /// The anchors those rows are drawn from, by place: without any that is
    /// still being measured.
    func anchors(
        of places: [TrailPlace],
        along route: [RouteCoordinate],
        for owner: UUID
    ) -> [UUID: TrailPlaceAnchor] {
        // Read whatever else happens, so an answer landing later redraws every
        // screen that drew without it.
        _ = revision
        guard route.count > 1, !places.isEmpty else { return [:] }
        var entry = measured[owner].flatMap { $0.route == route ? $0 : nil } ?? Measured(route: route)
        // The storage just read, so the next comparison is answered by
        // identity.
        entry.route = route
        let missing = places.filter { !entry.hasMeasured($0) }
        if !missing.isEmpty {
            if (route.count - 1) * missing.count <= budget {
                entry.record(measure(missing, route), of: missing)
            } else {
                request(missing, along: route, for: owner)
            }
        }
        // A moved or removed place's old anchor is not kept.
        entry.keep(only: Set(places.map(Spot.init)))
        remember(entry, for: owner)
        let known = places.compactMap { place in entry.anchors[Spot(place)].map { (place.id, $0) } }
        // Two rows sharing an id, which nothing writes, must not trap.
        return Dictionary(known, uniquingKeysWith: { first, _ in first })
    }

    private func request(_ places: [TrailPlace], along route: [RouteCoordinate], for owner: UUID) {
        let wanted = Request(route: route, spots: Set(places.map(Spot.init)))
        if let flying = inFlight[owner], flying.route == route, wanted.spots.isSubset(of: flying.spots) { return }
        inFlight[owner] = wanted
        Task { [weak self, measure] in
            let anchors = await Self.measuring(places, along: route, with: measure)
            self?.land(anchors, of: places, along: route, for: owner, answering: wanted)
        }
    }

    @concurrent
    nonisolated private static func measuring(
        _ places: [TrailPlace],
        along route: [RouteCoordinate],
        with measure: Measure
    ) async -> [UUID: TrailPlaceAnchor] {
        measure(places, route)
    }

    private func land(
        _ anchors: [UUID: TrailPlaceAnchor],
        of places: [TrailPlace],
        along route: [RouteCoordinate],
        for owner: UUID,
        answering request: Request
    ) {
        if inFlight[owner] == request { inFlight[owner] = nil }
        // The line was edited while this was out, or the owner is no longer
        // kept: this answer is about neither.
        guard var entry = measured[owner], entry.route == route else { return }
        entry.record(anchors, of: places)
        // Stored where the owner sits: an answer is not a read, and does not
        // make the owner any more recent.
        measured[owner] = entry
        revision += 1
    }

    private func remember(_ entry: Measured, for owner: UUID) {
        // Moved to the end, so `removeFirst` drops the least recently read.
        measured[owner] = entry
        measured.move(keys: CollectionOfOne(owner), to: measured.count)
        while measured.count > Self.keptHikes {
            inFlight[measured.removeFirst().key] = nil
        }
    }
}

/// A place as far as its anchor is concerned. Its name, kind and note are not
/// here, so changing them keeps the anchor.
nonisolated private struct Spot: Hashable {
    let id: UUID
    let latitude: Double
    let longitude: Double

    init(_ place: TrailPlace) {
        id = place.id
        latitude = place.latitude
        longitude = place.longitude
    }
}

private struct Measured {
    var route: [RouteCoordinate]
    var anchors: [Spot: TrailPlaceAnchor] = [:]
    /// The spots measured along `route` that came back with no anchor.
    var unanchored: Set<Spot> = []

    func hasMeasured(_ place: TrailPlace) -> Bool {
        let spot = Spot(place)
        return anchors[spot] != nil || unanchored.contains(spot)
    }

    mutating func record(_ measured: [UUID: TrailPlaceAnchor], of places: [TrailPlace]) {
        for place in places {
            let spot = Spot(place)
            if let anchor = measured[place.id] {
                anchors[spot] = anchor
                unanchored.remove(spot)
            } else {
                unanchored.insert(spot)
            }
        }
    }

    mutating func keep(only spots: Set<Spot>) {
        anchors = anchors.filter { spots.contains($0.key) }
        unanchored.formIntersection(spots)
    }
}

private struct Request: Equatable {
    let route: [RouteCoordinate]
    let spots: Set<Spot>
}

nonisolated extension TrailPlaceOrder {
    /// `places` in the order they are met along `route`, for a file or a link,
    /// which nothing makes again once a screen's measuring lands. Only the
    /// places missing from `anchors` are measured, so call it off the main
    /// actor.
    static func inWalkingOrder(
        _ places: [TrailPlace],
        along route: [RouteCoordinate],
        measured anchors: [UUID: TrailPlaceAnchor]
    ) -> [TrailPlace] {
        let missing = places.filter { anchors[$0.id] == nil }
        let found = Self.anchors(of: missing, along: route)
        return ordered(places, anchors: anchors.merging(found) { known, _ in known }).map(\.place)
    }
}

extension Hike {
    /// ``orderedPlaces``, from `rows` where there is one, and measured on the
    /// spot where there is not, as in a preview.
    func orderedPlaces(preparedBy rows: HikePlaceRows?) -> [TrailPlaceRow] {
        rows?.rows(of: self) ?? orderedPlaces
    }

    /// The same, along `route`: the line as the hike's screen read it off the
    /// main actor. Before that line lands, `route` is empty and the places come
    /// unmeasured.
    func orderedPlaces(along route: [RouteCoordinate], preparedBy rows: HikePlaceRows?) -> [TrailPlaceRow] {
        guard isAttached else { return [] }
        return rows?.rows(of: places, along: route, for: id) ?? TrailPlaceOrder.ordered(places, along: route)
    }

    /// What `rows` has measured of those places by now: what a file or a link
    /// is given to finish. See ``TrailPlaceOrder/inWalkingOrder(_:along:measured:)``.
    func placeAnchors(along route: [RouteCoordinate], preparedBy rows: HikePlaceRows?) -> [UUID: TrailPlaceAnchor] {
        guard isAttached, let rows else { return [:] }
        return rows.anchors(of: places, along: route, for: id)
    }

    /// The same along `line`, for every screen about a saved hike. `nil` on a
    /// recording's, which has no line until Stop.
    func orderedPlaces(on line: ShownLine?, preparedBy rows: HikePlaceRows?) -> [TrailPlaceRow] {
        guard let line else { return orderedPlaces(preparedBy: rows) }
        return orderedPlaces(along: line.current?.route ?? [], preparedBy: rows)
    }

    /// One of the hike's places with where it sits, or `nil` for one that has
    /// gone, which closes its card.
    func placeRow(id: UUID, on line: ShownLine?, preparedBy rows: HikePlaceRows?) -> TrailPlaceRow? {
        orderedPlaces(on: line, preparedBy: rows).first { $0.id == id }
    }
}
