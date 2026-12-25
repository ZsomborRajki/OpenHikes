//
//  HikePlacesNearbySession.swift
//  OpenHikes
//
//  What *Places Nearby* has found and asked. ``SheetPresentation`` keeps it
//  while the screen is on the stack, because a turn of the phone builds the
//  screen again.
//
//  It also keeps the list as last ranked. Which places are offered and how far
//  each is from the hiker are measured for every place, and depend only on the
//  places and the origin, so they are measured again only when one of those
//  differs.
//

import CoreLocation
import Observation
import OpenHikesData

@Observable
final class HikePlacesNearbySession: SheetSession {
    let search = HikePlacesAroundSearch()
    /// What the rows are measured from: the hiker as the screen opened, or the
    /// middle of the first search where there was no fix.
    var origin: CLLocationCoordinate2D?
    var asked = PlacesNearbySearch()
    /// How often the hiker had moved the map (``TrailPlacesAround/hikerMoves``)
    /// as the screen opened with no walk and no fix to look around: the first
    /// fix does not move a map they have moved since. `nil` once anything has
    /// been asked about.
    var movesBeforeFix: Int?

    /// Not observed: what it is ranked from is, and keeping a ranking must not
    /// redraw the body that asked for it.
    @ObservationIgnored private var ranking: PlacesNearbyRanking

    init(ranking: PlacesNearbyRanking = PlacesNearbyRanking()) {
        self.ranking = ranking
    }

    /// Nothing: ``search`` never asks here. The map's finder does, and the
    /// screen withdraws that as it lets the map go.
    func end() { /* intentionally empty */ }

    /// ``HikePlacesAroundSearch/candidates(showing:held:)``, worked out again
    /// only when the found places on offer or `held` have changed. Reads what
    /// was found as a body would, so the body that asks is drawn again when it
    /// grows.
    func candidates(showing symbols: Set<TrailPlaceSymbol>, held: [TrailPlace]) -> [TrailPlaceRow] {
        ranking.candidates(eligible: search.eligible(showing: symbols), held: held)
    }

    /// The walk's own places and the found ones not on it, nearest ``origin``
    /// first, ranked again only when one of them has changed. Reads the origin
    /// as a body would.
    func entries(held: [TrailPlaceRow], candidates: [TrailPlaceRow]) -> [PlacesNearbyEntry] {
        ranking.entries(held: held, candidates: candidates, from: origin)
    }
}

/// *Places Nearby*'s offer and its rows as last worked out, and what from.
struct PlacesNearbyRanking {
    /// ``TrailPlaceHolding/unheld(_:by:)`` outside a test.
    typealias Exclude = @MainActor (_ eligible: [TrailPlaceRow], _ held: [TrailPlace]) -> [TrailPlaceRow]

    /// ``PlacesNearbyEntry/sorted(held:candidates:from:)`` outside a test.
    typealias Rank = @MainActor (
        _ held: [TrailPlaceRow],
        _ candidates: [TrailPlaceRow],
        _ origin: CLLocationCoordinate2D?
    ) -> [PlacesNearbyEntry]

    private struct Excluded {
        let eligible: [TrailPlaceRow]
        /// A set, because their order changes nothing about what is offered.
        let held: Set<TrailPlace>
        let candidates: [TrailPlaceRow]
    }

    private struct Ranked {
        let held: [TrailPlaceRow]
        let candidates: [TrailPlaceRow]
        let origin: CLLocationCoordinate2D?
        let entries: [PlacesNearbyEntry]

        /// Whether these are the rows for `held` and `candidates` from
        /// `origin`. Rows are compared whole: a place renamed keeps its rank
        /// and still has to show its new name.
        func answers(
            held: [TrailPlaceRow],
            candidates: [TrailPlaceRow],
            from origin: CLLocationCoordinate2D?
        ) -> Bool {
            self.origin?.latitude == origin?.latitude
                && self.origin?.longitude == origin?.longitude
                && self.held == held
                && self.candidates == candidates
        }
    }

    private let exclude: Exclude
    private let rank: Rank
    private var excluded: Excluded?
    private var last: Ranked?

    init(
        exclude: @escaping Exclude = TrailPlaceHolding.unheld(_:by:),
        rank: @escaping Rank = PlacesNearbyEntry.sorted(held:candidates:from:)
    ) {
        self.exclude = exclude
        self.rank = rank
    }

    /// `eligible` less the places `held` already has.
    mutating func candidates(eligible: [TrailPlaceRow], held: [TrailPlace]) -> [TrailPlaceRow] {
        let holding = Set(held)
        if let excluded, excluded.held == holding, excluded.eligible == eligible { return excluded.candidates }
        let candidates = exclude(eligible, held)
        excluded = Excluded(eligible: eligible, held: holding, candidates: candidates)
        return candidates
    }

    /// ``PlacesNearbyEntry/sorted(held:candidates:from:)``, asked only when the
    /// places or the origin have changed.
    mutating func entries(
        held: [TrailPlaceRow],
        candidates: [TrailPlaceRow],
        from origin: CLLocationCoordinate2D?
    ) -> [PlacesNearbyEntry] {
        if let last, last.answers(held: held, candidates: candidates, from: origin) { return last.entries }
        let entries = rank(held, candidates, origin)
        last = Ranked(held: held, candidates: candidates, origin: origin, entries: entries)
        return entries
    }
}
