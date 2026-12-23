//
//  HikePlacesNearbyView.swift
//  OpenHikes
//
//  *Places Nearby*: what OpenStreetMap has mapped around a walk being recorded,
//  to add to it one place at a time.
//
//  *Places Around Trail* for a line that does not exist until Stop. So there is
//  no *Within* segment: the screen frames the walk so far and the hiker
//  (``PlacesNearbyFrame``) and asks about that once, and *Search This Area*
//  asks about wherever the hiker moves the map. Never a search for each pan.
//  The rest is ``PlacesAroundScreen``'s.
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
    /// The walk recorded so far, read once as the screen opens.
    var line: () -> [CLLocationCoordinate2D] = { [] }
    /// Where the hiker is, read once as the screen opens: what every row's
    /// distance is measured from.
    var position: () -> CLLocationCoordinate2D? = { nil }
    /// Brings the sheet down to its middle, so the map is in view.
    var onShowMap: () -> Void = { /* no-op default */ }
    var onOpenPhoto: (HikePhoto) -> Void = { _ in /* no-op default */ }
    var onAddPlace: (HikePlaceSpot) -> Void = { _ in /* no-op default */ }

    private var filter: TrailPlaceFilter { around.finder.filter }

    var body: some View {
        // Measured again only when a place or the origin has changed: see
        // ``HikePlacesNearbySession``.
        let candidates = session.candidates(showing: filter.shown, held: hike.places)
        let entries = session.entries(
            held: hike.orderedPlaces(preparedBy: placePins?.placeRows),
            candidates: candidates
        )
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
                    PlacesNearbyStatus(finder: around.finder, isEmpty: entries.isEmpty, onRetry: retry)
                    list(entries, rows: rows)
                    footer
                }
            }
        )
        .navigationTitle(Text("Places Nearby"))
        .onChange(of: filter.hidden) { askAgainIfOwed() }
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
                    rows.row(nearby.entry, distance: nearby.meters.map(Self.length))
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

    private static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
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
        guard let region = PlacesNearbyFrame.region(line: line(), position: here) else { return }
        session.origin = here ?? region.center
        mapController.show(region)
        ask(PlacesNearbyFrame.area(of: region))
    }

    private func receive(_ places: [TrailPlace]) {
        // No line to measure along: the rows are ordered by distance from the
        // hiker.
        session.search.receiveArea(places, along: [])
        session.asked.answer(keeping: filter.shown)
        // A kind switched on while this was out was refused then.
        askAgainIfOwed()
    }

    private func ask(_ area: CommunitySearchArea) {
        if session.origin == nil { session.origin = area.coordinate }
        let symbols = filter.shown
        let isTaken = around.finder.search(in: area, along: [], avoiding: hike.places)
        session.asked.ask(area, for: symbols, isTaken: isTaken)
    }

    private func retry() {
        if let area = session.asked.area { ask(area) }
    }

    /// Asks the last area again when a kind it left out has been switched on,
    /// or when it never answered.
    private func askAgainIfOwed() {
        let isSearching = around.finder.isSearching
        if let area = session.asked.owed(showing: filter.shown, isSearching: isSearching) { ask(area) }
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
    /// kind was left out of, or one whose request was cut off.
    func owed(showing shown: Set<TrailPlaceSymbol>, isSearching: Bool) -> CommunitySearchArea? {
        guard !shown.isEmpty else { return nil }
        return widened(showing: shown) ?? (isSearching ? nil : interrupted)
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
    mutating func answer(keeping shown: Set<TrailPlaceSymbol>) {
        isAnswered = true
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

/// What the last search has to say, over the list. Its own view, because the
/// finder's area moves every time the map settles, and a pan must not redraw
/// the list.
private struct PlacesNearbyStatus: View {
    let finder: TrailPointFinder
    let isEmpty: Bool
    let onRetry: () -> Void

    var body: some View {
        // Before the spinner: with every kind off, what is still out can add
        // nothing to the list.
        if finder.needsKind {
            TrailPlaceKindPrompt()
        } else if finder.isSearching {
            HStack(spacing: 8) {
                ProgressView()
                Text("Looking around here…")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("places-nearby-searching")
        } else if case .outage(let outage) = finder.notice {
            if isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t Search", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(TrailPointNotice.outage(outage).caption.text)
                } actions: {
                    Button("Try Again", action: onRetry)
                        .glassButtonStyle()
                }
            } else {
                Label(TrailPointNotice.outage(outage).caption.text, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } else if isEmpty, finder.notice == .nothingHere {
            ContentUnavailableView(
                "Nothing Mapped",
                systemImage: "mappin.slash",
                description: Text("OpenStreetMap has nothing of these kinds here. Move the map to look somewhere else.")
            )
        } else if isEmpty, finder.notice == .everythingHeld {
            Label(TrailPointNotice.everythingHeld.caption.text, systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if isEmpty, finder.searchableArea == nil {
            ContentUnavailableView(
                "Zoom In to Search",
                systemImage: "plus.magnifyingglass",
                description: Text("The map shows too wide an area to search. Zoom in, then tap Search This Area.")
            )
        }
    }
}
