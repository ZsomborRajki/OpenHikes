//
//  HikePlacesAroundSearch.swift
//  OpenHikes
//
//  What *Places Around Trail* has found, and what of it the screen shows.
//
//  - **Asked once, filtered many times.** Every answer keeps where it sits
//    against the line, so narrowing *Within* or switching a kind off is a
//    filter. Only widening *Within*, or switching on a kind the last request
//    left out, asks again. See ``HikePlacesAroundSearch/needsSearch(showing:)``
//    for when a search counts as asked.
//  - **A place from *Search This Area* is shown whatever the reach**, because
//    the hiker asked about that spot.
//  - **Kept by ``SheetPresentation`` while the screen is on the stack**,
//    because a turn of the phone builds the screen again. A request goes on
//    through a turn, or under a screen pushed over this one, and is withdrawn
//    when the screen is popped.
//

import Algorithms
import CoreLocation
import Foundation
import Observation
import OpenHikesData
import os
import SwiftData

enum TrailPlaceReach: Hashable, Identifiable {
    case around
    case nearby
    /// What a hiker walking the line passes: the maker's save rule.
    case onTrail

    /// The segments, nearest first.
    static let choices: [Self] = [.onTrail, .nearby, .around]

    var id: Self { self }

    var meters: Double {
        switch self {
        case .onTrail: TrailPlaceAnchor.touchedOffRouteMeters
        case .nearby: 500
        case .around: 1000
        }
    }

    /// The segment's words: *On Trail*, or a distance in the hiker's units.
    var label: String {
        switch self {
        case .onTrail:
            String(localized: "On Trail")
        case .nearby, .around:
            HikeFormat.length(meters)
        }
    }

    /// ``label`` as VoiceOver is given it.
    var spokenLabel: String {
        switch self {
        case .onTrail: label
        case .nearby, .around: HikeFormat.spokenLength(meters)
        }
    }
}

nonisolated struct TrailPlaceAroundEntry: Identifiable, Equatable {
    let row: TrailPlaceRow
    let isAdded: Bool

    var id: UUID { row.id }
}

/// The two sections of the list, what the line passes and what is near it, each
/// in walking order.
struct TrailPlaceAroundListing: Equatable {
    var onTrail: [TrailPlaceAroundEntry]
    var nearby: [TrailPlaceAroundEntry]

    var isEmpty: Bool { onTrail.isEmpty && nearby.isEmpty }

    /// The hike's own places and the found ones not on it, merged in walking
    /// order. A place too far off to be described by a distance along the line
    /// sorts after every one that can be, nearest the line first. Places that
    /// tie keep the order they came in, the hike's own first, because
    /// `sorted(by:)` is stable.
    init(held: [TrailPlaceRow], candidates: [TrailPlaceRow]) {
        let entries = held.map { TrailPlaceAroundEntry(row: $0, isAdded: true) }
            + candidates.map { TrailPlaceAroundEntry(row: $0, isAdded: false) }
        // `partitioned(by:)` answers (does not satisfy, satisfies), and each
        // half keeps its order.
        (nearby, onTrail) = entries.sorted { Self.key($0.row) < Self.key($1.row) }.partitioned(by: \.row.isOnTheLine)
    }

    private static func key(_ row: TrailPlaceRow) -> (along: Double, off: Double) {
        (row.anchor?.distanceAlongRouteMeters ?? .infinity, row.offRouteMeters ?? .infinity)
    }
}

nonisolated private extension TrailPlaceRow {
    /// See ``TrailPlace/drawn(showing:)``.
    func drawn(showing shown: Set<TrailPlaceSymbol>) -> Self? {
        guard let drawn = place.drawn(showing: shown) else { return nil }
        guard drawn.symbol != place.symbol else { return self }
        var row = self
        row.place = drawn
        return row
    }
}

@MainActor
@Observable
final class HikePlacesAroundSearch: SheetSession {
    enum Phase: Equatable {
        /// Nothing asked, or the request cut off before it found anything.
        case idle
        /// Never on *Places Nearby*, whose requests are the map's finder's.
        case searching
        case found
        /// Refused with nothing found, here or on this device.
        case failed(CuratedTrailOutage)
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "Places")

    private(set) var phase = Phase.idle
    /// Why the screen's own question was refused, until it is answered.
    private(set) var outage: CuratedTrailOutage?
    /// Everything found, each as the kind it was last found as, and not
    /// filtered by reach, kind or what the hike holds: see
    /// ``candidates(showing:held:)``.
    private(set) var found: [TrailPlaceRow] = []
    /// The places *Search This Area* found, shown whatever the reach.
    private(set) var askedAbout: Set<UUID> = []
    var reach = TrailPlaceReach.around
    /// The place whose card is open. After a turn, the screen in the new host
    /// presents the card again from it.
    var selection: UUID?

    /// The id each place in ``found`` is listed under. Written only in
    /// ``merge(_:)``, beside it.
    @ObservationIgnored private var ids: [TrailPlaceSearchKey: UUID] = [:]
    @ObservationIgnored private var searchedReach: Double?
    @ObservationIgnored private var searchedSymbols: Set<TrailPlaceSymbol> = []
    /// How far out and for which kinds the request that is out asks.
    @ObservationIgnored private var asking: (reach: Double, symbols: Set<TrailPlaceSymbol>)?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Whether the line has to be asked about again to show what is chosen: a
    /// wider reach than was asked for, or a kind the last request left out. A
    /// request still out counts as asked, because a turn of the phone builds
    /// the screen again while one can be out.
    func needsSearch(showing symbols: Set<TrailPlaceSymbol>) -> Bool {
        if let asking, reach.meters <= asking.reach, symbols.isSubset(of: asking.symbols) { return false }
        guard let searchedReach else { return true }
        return reach.meters > searchedReach || !symbols.isSubset(of: searchedSymbols)
    }

    static func isSearchable(_ route: [RouteCoordinate]) -> Bool { route.count > 1 }

    /// ``search(along:from:showing:)``, if there is something to ask, and
    /// otherwise `nil` with nothing changed. An empty line must not be asked
    /// about: it answers at once with nothing, and the line that lands after it
    /// would count as asked.
    @discardableResult func ask(
        along route: [RouteCoordinate],
        from source: (any TrailPointSourcing)?,
        showing symbols: Set<TrailPlaceSymbol>
    ) -> Task<Void, Never>? {
        guard Self.isSearchable(route), let source, !symbols.isEmpty else { return nil }
        return search(along: route, from: source, showing: symbols)
    }

    /// Asks about `route`, as far out as ``reach``. What the hike holds is left
    /// out of the list and not of the request, so a place removed while the
    /// screen is up is offered again without asking again.
    @discardableResult func search(
        along route: [RouteCoordinate],
        from source: any TrailPointSourcing,
        showing symbols: Set<TrailPlaceSymbol>
    ) -> Task<Void, Never> {
        task?.cancel()
        phase = .searching
        let asked = max(reach.meters, searchedReach ?? 0)
        asking = (asked, symbols)
        let search = Task { [weak self] in
            let outcome: TrailPlaceCorridorSearch.Outcome
            do {
                outcome = try await TrailPlaceCorridorSearch.search(
                    along: route,
                    from: source,
                    showing: symbols,
                    reaching: asked
                )
            } catch {
                // Only a cancellation is thrown. One that is not this task's
                // own came from the source, and nothing else will end it.
                if !Task.isCancelled { self?.endUnanswered() }
                return
            }
            guard let self, !Task.isCancelled else { return }
            receive(outcome, reach: asked, symbols: symbols)
        }
        task = search
        return search
    }

    func receive(_ outcome: TrailPlaceCorridorSearch.Outcome, reach: Double, symbols: Set<TrailPlaceSymbol>) {
        asking = nil
        merge(outcome.rows)
        // A refused answer does not say the line has been asked about, so it is
        // tried again the next time anything changes.
        if let refusal = outcome.outage {
            Self.logger.info("A search around a trail was refused: \(String(describing: refusal), privacy: .public)")
        } else {
            searchedReach = reach
            searchedSymbols = symbols
        }
        land(refusal: outcome.outage)
    }

    /// Takes the answer to *Places Nearby*'s question, which has no line to
    /// measure along.
    func receive(_ answer: TrailPointAnswer) {
        askedAbout.formUnion(merge((answer.places + answer.held).map { TrailPlaceRow(place: $0) }))
        land(refusal: answer.outage)
    }

    private func land(refusal: CuratedTrailOutage?) {
        outage = refusal
        phase = refusal.flatMap { found.isEmpty ? .failed($0) : nil } ?? .found
    }

    /// Takes what *Search This Area* found, measured against `route` off the
    /// main actor. A refusal stays the line's: an area does not answer for it,
    /// and has the caption on the map's pill for its own.
    @discardableResult func receiveArea(_ places: [TrailPlace], along route: [RouteCoordinate]) -> Task<Void, Never> {
        Task { [weak self] in
            let rows = await Self.ordered(places, along: route)
            guard let self else { return }
            askedAbout.formUnion(merge(rows))
            if phase != .searching, !found.isEmpty { phase = .found }
        }
    }

    /// The found places the list and the map offer, each drawn as the first of
    /// its kinds that is switched on: within reach or asked about, and not
    /// already on the hike.
    func candidates(showing symbols: Set<TrailPlaceSymbol>, held: [TrailPlace]) -> [TrailPlaceRow] {
        TrailPlaceHolding.unheld(eligible(showing: symbols), by: held)
    }

    /// ``candidates(showing:held:)`` before ``TrailPlaceHolding`` takes out
    /// what the hike holds, which compares each of these with each place it
    /// holds. ``HikePlacesNearbySession`` keeps that answer.
    func eligible(showing symbols: Set<TrailPlaceSymbol>) -> [TrailPlaceRow] {
        found.compactMap { row in
            let near = row.offRouteMeters.map { $0 <= reach.meters } ?? false
            return near || askedAbout.contains(row.id) ? row.drawn(showing: symbols) : nil
        }
    }

    /// The found place `id`, drawn as the list and the map draw it, or as it
    /// was last found once every kind it is has been switched off under its
    /// open card. Reads through the whole list, so it is for that card and a
    /// tap on ⊕, never for each row.
    func row(_ id: UUID, showing symbols: Set<TrailPlaceSymbol>) -> TrailPlaceRow? {
        found.first { $0.id == id }.map { $0.drawn(showing: symbols) ?? $0 }
    }

    /// Puts one found place on `hike`, as the kind it is drawn as, and saves
    /// it, answering whether it went in. A refused save throws with the hike as
    /// it was.
    @discardableResult func add(
        _ id: UUID,
        showing symbols: Set<TrailPlaceSymbol>,
        to hike: Hike,
        in context: ModelContext,
        save: HikePlaceChange.Save = { try $0.save() }
    ) throws(HikePlaceRefusal) -> Bool {
        guard let place = row(id, showing: symbols)?.place else { return false }
        return try HikePlaceChange.add(place, to: hike, in: context, save: save)
    }

    /// Withdraws the request that is out, and leaves what was found.
    func end() {
        task?.cancel()
        task = nil
        endUnanswered()
    }

    private func endUnanswered() {
        asking = nil
        if phase == .searching { phase = found.isEmpty ? .idle : .found }
    }

    /// Adds the rows not already found, one of each OpenStreetMap element, and
    /// answers the ids that now stand for every row given. An element found
    /// before takes the kinds it has now beside those it had. One pass over
    /// `rows`, because a search can answer with thousands and this runs on the
    /// main actor.
    @discardableResult private func merge(_ rows: [TrailPlaceRow]) -> Set<UUID> {
        var added: [TrailPlaceRow] = []
        var again: [UUID: TrailPlace] = [:]
        let standing = rows.map { row in
            let key = TrailPlaceSearchKey(row.place)
            if let id = ids[key] {
                again[id] = row.place
                return id
            }
            ids[key] = row.id
            added.append(row)
            return row.id
        }
        let changed = found.indices.compactMap { index -> (index: Int, place: TrailPlace)? in
            guard let later = again[found[index].id] else { return nil }
            let place = found[index].place.foundAgain(as: later)
            return place == found[index].place ? nil : (index, place)
        }
        for (index, place) in changed { found[index].place = place }
        if !added.isEmpty { found += added }
        return Set(standing)
    }

    @concurrent
    nonisolated private static func ordered(
        _ places: [TrailPlace],
        along route: [RouteCoordinate]
    ) async -> [TrailPlaceRow] {
        TrailPlaceOrder.ordered(places, along: route)
    }
}
