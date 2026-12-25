//
//  HikePlacesNearbyView.swift
//  OpenHikes
//
//  *Places Nearby*: what OpenStreetMap has mapped around a walk being recorded,
//  to add to it one place at a time.
//
//  *Places Around Trail* for a line that does not exist until Stop. So there is
//  no *Within* segment: the screen frames the walk so far and the hiker
//  (``PlacesNearbyFrame``) and asks about that once, as it opens or at the
//  walk's first fix, and *Search This Area* asks about wherever the hiker moves
//  the map. Never a search for each pan. The rest is ``PlacesAroundScreen``'s.
//

import CoreLocation
import MapKit
import OpenHikesData
import SwiftUI

struct HikePlacesNearbyView: View {
    let hike: Hike
    let around: TrailPlacesAround
    let mapController: MapController
    var placePins: TrailPlacePinController?
    var photoPins: PhotoMapPinController?
    /// What the screen has found and asked: see ``HikePlacesNearbySession``.
    let session: HikePlacesNearbySession
    /// The walk recorded so far, read as the first search is asked.
    var line: () -> [CLLocationCoordinate2D] = { [] }
    /// Where the hiker is, read as the first search is asked: what every row's
    /// distance is measured from.
    var position: () -> CLLocationCoordinate2D? = { nil }
    /// Whether the walk has a fix yet. The one of the three that is observed,
    /// and never by a body.
    var hasFix: () -> Bool = { false }
    /// Brings the sheet down to its middle, so the map is in view.
    var onShowMap: () -> Void = { /* no-op default */ }
    var onOpenPhoto: (HikePhoto) -> Void = { _ in /* no-op default */ }
    var onAddPlace: (HikePlaceSpot) -> Void = { _ in /* no-op default */ }

    private var filter: TrailPlaceFilter { around.finder.filter }

    var body: some View {
        let held = hike.orderedPlaces(preparedBy: placePins?.placeRows)
        // Measured again only when a place or the origin has changed: see
        // ``HikePlacesNearbySession``.
        let candidates = session.candidates(showing: filter.shown, held: held.map(\.place))
        let entries = session.entries(held: held, candidates: candidates)
        PlacesAroundScreen(
            hike: hike,
            line: nil,
            around: around,
            mapController: mapController,
            placePins: placePins,
            photoPins: photoPins,
            search: session.search,
            candidates: candidates,
            onShowMap: onShowMap,
            onOpenPhoto: onOpenPhoto,
            onAddPlace: onAddPlace,
            onAttach: askFirst,
            onSearchArea: {
                if let area = around.finder.searchableArea { ask(area) }
            },
            onFound: receive,
            content: { rows in
                VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
                    TrailPlaceKindChips(filter: filter)
                    PlacesSearchStatus(
                        search: session.search,
                        finder: around.finder,
                        needsKind: around.finder.needsKind,
                        needsFix: session.movesBeforeFix != nil,
                        offersNothing: candidates.isEmpty,
                        listsNothing: entries.isEmpty,
                        searching: "Looking around here…",
                        nothingMapped: """
                        OpenStreetMap has nothing of these kinds here. Move the map to look somewhere else.
                        """,
                        onRetry: retry
                    )
                    list(entries, rows: rows)
                    footer
                }
            }
        )
        .navigationTitle(Text("Places Nearby"))
        .onChange(of: filter.hidden) { askAgainIfOwed() }
        .modifier(FirstFixWait(isWaiting: session.movesBeforeFix != nil, hasFix: hasFix, ask: askFirst))
        .accessibilityIdentifier("places-nearby-screen")
    }

    /// A plain `VStack` and not a lazy one: the side panel stands as tall as
    /// what the scroll view scrolls (``SidePanelFit``), and a lazy stack's
    /// height is an estimate until its rows are built.
    @ViewBuilder
    private func list(_ entries: [PlacesNearbyEntry], rows: PlacesAroundRows) -> some View {
        if !entries.isEmpty {
            VStack(spacing: 0) {
                ForEach(entries) { nearby in
                    rows.row(nearby.entry, distanceMeters: nearby.meters)
                    if nearby.id != entries.last?.id { Divider() }
                }
            }
            .placeCardGroup()
            .accessibilityIdentifier("places-nearby-list")
        }
    }

    private var footer: some View {
        Text("Places from OpenStreetMap in the area on the map. Press and hold the map to add your own.")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    // MARK: - What the screen does

    /// The frame around the walk and the hiker, asked about once. When the
    /// screen comes back, from a push over it or a turn of the phone, the map
    /// stays where the hiker left it, and only a search that never answered is
    /// asked again.
    private func askFirst() {
        if session.asked.hasAsked {
            if let area = session.asked.interrupted { ask(area) }
            return
        }
        let here = position()
        guard let region = PlacesNearbyFrame.region(line: line(), position: here) else {
            session.movesBeforeFix = session.movesBeforeFix ?? around.hikerMoves
            return
        }
        session.origin = here ?? region.center
        if (session.movesBeforeFix ?? around.hikerMoves) == around.hikerMoves { mapController.show(region) }
        ask(PlacesNearbyFrame.area(of: region))
    }

    private func receive(_ answer: TrailPointAnswer) {
        session.search.receive(answer)
        session.asked.answer(keeping: filter.shown, isCut: answer.isCut)
        // A kind switched on while this was out was refused then.
        askAgainIfOwed()
    }

    private func ask(_ area: CommunitySearchArea) {
        session.movesBeforeFix = nil
        if session.origin == nil { session.origin = area.coordinate }
        let symbols = filter.shown
        let isTaken = around.finder.search(in: area, along: [], avoiding: hike.places)
        session.asked.ask(area, for: symbols, isTaken: isTaken)
    }

    private func retry() {
        if let area = session.asked.area { ask(area) }
    }

    /// Asks the last area again when ``PlacesNearbySearch`` says it is owed.
    private func askAgainIfOwed() {
        let area = session.asked.owed(
            showing: filter.shown,
            isSearching: around.finder.isSearching,
            listsNothing: hike.places.isEmpty
                && session.search.candidates(showing: filter.shown, held: []).isEmpty
        )
        if let area { ask(area) }
    }
}

/// Asks at the walk's first fix, once, where the screen opened before it.
///
/// A `ViewModifier`, because `scenePhase` invalidates the view that declares
/// it. A recording takes its fixes behind the lock screen too, where nothing is
/// to be searched or drawn, so a fix that comes there waits for the app.
private struct FirstFixWait: ViewModifier {
    let isWaiting: Bool
    let hasFix: () -> Bool
    let ask: () -> Void

    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let isWatching = isWaiting && scenePhase == .active
        return content.task(id: isWatching) {
            guard isWatching else { return }
            for await isLocated in observedValues({ hasFix() }) where isLocated && !Task.isCancelled {
                ask()
                return
            }
        }
    }
}

/// What *Places Nearby* has asked the finder, and whether it has answered.
///
/// The kinds are those of the last request the finder *took*. One switched on
/// while a search is out is refused, and recorded as asked it would never be
/// asked for.
struct PlacesNearbySearch: Equatable {
    /// The area last asked about, whether or not the finder took it.
    private(set) var area: CommunitySearchArea?
    /// The kinds of the last request the finder took. Empty until it takes one,
    /// so the first kind switched on asks.
    private(set) var symbols: Set<TrailPlaceSymbol> = []
    private(set) var isAnswered = false
    /// The kinds the last answer was for, where it was cut
    /// (``TrailPointAnswer/isCut``), and none where it was whole.
    private(set) var cutAmong: Set<TrailPlaceSymbol> = []

    /// Whether the screen has framed the map and asked about it, which it does
    /// once.
    var hasAsked: Bool { area != nil }

    /// The area to ask again as the screen comes back, if the last request
    /// never answered: a screen pushed over this one takes the map's claim,
    /// which cancels the search that is out.
    var interrupted: CommunitySearchArea? { isAnswered ? nil : area }

    /// The area to ask again when `shown` holds a kind the last request left
    /// out.
    func widened(showing shown: Set<TrailPlaceSymbol>) -> CommunitySearchArea? {
        shown.isSubset(of: symbols) ? nil : area
    }

    /// The area to ask again now that `shown` are the kinds switched on: one a
    /// kind was left out of, one whose request was cut off, or one that holds
    /// more than was handed over while nothing of `shown` is on the list. In a
    /// town the nearest places can all be car parks, and an empty list without
    /// them would say that no hut is mapped. An answer for `shown` alone is
    /// never asked for again, or a cut one would be asked for without end.
    func owed(
        showing shown: Set<TrailPlaceSymbol>,
        isSearching: Bool,
        listsNothing: Bool = false
    ) -> CommunitySearchArea? {
        guard !shown.isEmpty else { return nil }
        let isCutAway = listsNothing && !cutAmong.isEmpty && cutAmong != shown
        let unfinished = isCutAway ? area : interrupted
        return widened(showing: shown) ?? (isSearching ? nil : unfinished)
    }

    /// Records asking about `area` for `symbols`. Only the area is kept when
    /// the finder refused.
    mutating func ask(_ area: CommunitySearchArea, for symbols: Set<TrailPlaceSymbol>, isTaken: Bool) {
        self.area = area
        guard isTaken else { return }
        self.symbols = symbols
        isAnswered = false
    }

    /// Records that the request out has answered. The finder drops a kind
    /// switched off while it was out, so switching it back on must ask again.
    mutating func answer(keeping shown: Set<TrailPlaceSymbol>, isCut: Bool = false) {
        isAnswered = true
        cutAmong = isCut ? symbols : []
        symbols.formIntersection(shown)
    }
}

struct PlacesNearbyEntry: Identifiable, Equatable {
    let entry: TrailPlaceAroundEntry
    /// `nil` only before anything has been asked, when there is no origin.
    let meters: Double?

    var id: UUID { entry.id }

    /// The walk's own places and the found ones not on it, nearest the hiker
    /// first. Places that tie, which with no origin is all of them, keep the
    /// order they came in, because `sorted(by:)` is stable.
    static func sorted(
        held: [TrailPlaceRow],
        candidates: [TrailPlaceRow],
        from origin: CLLocationCoordinate2D?
    ) -> [Self] {
        let entries = held.map { TrailPlaceAroundEntry(row: $0, isAdded: true) }
            + candidates.map { TrailPlaceAroundEntry(row: $0, isAdded: false) }
        // Measured before the sort, because the comparator would measure every
        // place again on every comparison.
        let measured = entries.map { entry in
            Self(
                entry: entry,
                meters: origin.map { RouteGeometry.distanceMeters(from: $0, to: entry.row.place.clCoordinate) }
            )
        }
        return measured.sorted { ($0.meters ?? .infinity) < ($1.meters ?? .infinity) }
    }
}
