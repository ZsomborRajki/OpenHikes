//
//  HikePlacesNearbySession.swift
//  OpenHikes
//
//  *Places Nearby*, held where a turn of the phone cannot reach it.
//
//  The screen is drawn in the sheet in portrait and in the side panel in
//  landscape, so a turn builds it again. While this was the screen's own
//  state, the one built in the new host had found nothing and asked nothing:
//  the open card closed, the map was framed afresh, and the area was asked
//  about again (#1170). ``SheetPresentation`` keeps one of these for each
//  *Places Nearby* on the stack, as it keeps *Places Around Trail*'s
//  ``HikePlacesAroundSearch``, and lets it go when the screen is popped.
//
//  ## The list, ranked once for what it is ranked from
//
//  The rows are nearest the hiker first — see ``PlacesNearbyEntry`` — which
//  is a distance for every place and a sort of all of them, and the screen's
//  body did both on every pass (#1706): a turn of the phone, a kind switched
//  on that nothing found is of, an answer that found only what had been found
//  already. The order depends on the places and the origin and on nothing
//  else, so the ranking is kept against them, as ``HikePlaceRows`` keeps
//  anchors against the line, and done again only when one of them differs.
//  Kept here rather than by the screen, so that the screen a turn builds in
//  the other host finds it too.
//

import CoreLocation
import Observation
import OpenHikesData

@Observable
final class HikePlacesNearbySession {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// What has been found, and the card open on one of it.
    let search = HikePlacesAroundSearch()
    /// What the rows are measured from: the hiker as the screen opened, or
    /// the middle of the first search where there was no fix to read.
    var origin: CLLocationCoordinate2D?
    /// What has been asked, so switching a kind on asks that area again,
    /// *Try Again* has something to retry, and coming back to the screen asks
    /// nothing unless a search was cut off.
    var asked = PlacesNearbySearch()

    /// The list as last ranked. Not observed: what it is ranked from is, and
    /// keeping a ranking must not redraw the body that asked for it.
    @ObservationIgnored private var ranking: PlacesNearbyRanking

    init(ranking: PlacesNearbyRanking = PlacesNearbyRanking()) {
        self.ranking = ranking
    }

    /// The walk's own places and the found ones not on it, nearest ``origin``
    /// first — ranked again only when one of them, or the origin, is not what
    /// it was the last time. Reads the origin as a body would, so the body
    /// that asks is drawn again when it moves.
    func entries(held: [TrailPlaceRow], candidates: [TrailPlaceRow]) -> [PlacesNearbyEntry] {
        ranking.entries(held: held, candidates: candidates, from: origin)
    }
}

/// *Places Nearby*'s rows as last ranked, and what they were ranked from —
/// see ``HikePlacesNearbySession``.
struct PlacesNearbyRanking {
    /// What puts the rows in order: ``PlacesNearbyEntry/sorted(held:candidates:from:)``
    /// outside a test.
    typealias Rank = @MainActor (
        _ held: [TrailPlaceRow],
        _ candidates: [TrailPlaceRow],
        _ origin: CLLocationCoordinate2D?
    ) -> [PlacesNearbyEntry]

    /// One ranking and what it was asked about.
    private struct Ranked {
        let held: [TrailPlaceRow]
        let candidates: [TrailPlaceRow]
        let origin: CLLocationCoordinate2D?
        let entries: [PlacesNearbyEntry]

        /// Whether these are the rows for `held` and `candidates` from
        /// `origin`. Each row is compared whole rather than by where it
        /// stands, because a row also carries what the list says: a place
        /// renamed keeps its rank, and still has to show its new name.
        func answers(
            held: [TrailPlaceRow],
            candidates: [TrailPlaceRow],
            from origin: CLLocationCoordinate2D?
        ) -> Bool {
            // `CLLocationCoordinate2D` is not `Equatable`.
            self.origin?.latitude == origin?.latitude
                && self.origin?.longitude == origin?.longitude
                && self.held == held
                && self.candidates == candidates
        }
    }

    private let rank: Rank
    private var last: Ranked?

    init(rank: @escaping Rank = PlacesNearbyEntry.sorted(held:candidates:from:)) {
        self.rank = rank
    }

    /// What ``PlacesNearbyEntry/sorted(held:candidates:from:)`` answers,
    /// asked only when the places or the origin are not the last ones asked
    /// about.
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
