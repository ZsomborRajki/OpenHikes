//
//  HikePlacesNearbyView.swift
//  OpenHikes
//
//  *Places Nearby*: what OpenStreetMap has mapped around a walk being
//  recorded, on the map and in a list, to add to it one at a time.
//
//  *Places Around Trail*'s screen for a line that does not exist yet. A saved
//  hike is asked about along its whole length, as far off it as the *Within*
//  segment says — see ``HikePlacesAroundView``. A recording has no line to ask
//  along until it stops, and the question a hiker has halfway round is *what
//  is around me*, so there is no segment: the screen frames the walk so far
//  and the hiker's position (``PlacesNearbyFrame``), asks about what that
//  frame shows, and after that *Search This Area* on the map asks about
//  wherever the hiker has moved it. Never a search per pan — see
//  ``TrailPointFinder`` on what Overpass allows.
//
//  Everything else is *Places Around Trail*'s, and drawn by the one screen
//  both are — see ``PlacesAroundScreen``: the kind chips, the pale pins
//  beside the walk's own, the card over the sheet that adds a place and then
//  photographs it, and a press on the map for a place of the hiker's own. A
//  place added here is on the recording at once, exactly as *Add Place* in the
//  recording screen's bar puts one there — through ``HikePlaceChange``.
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
    /// What the screen has found and asked, kept for it so a turn of the
    /// phone keeps them — see ``HikePlacesNearbySession``.
    let session: HikePlacesNearbySession
    /// The walk recorded so far, read once as the screen opens.
    var line: () -> [CLLocationCoordinate2D] = { [] }
    /// Where the hiker is, read once as the screen opens. What every row's
    /// distance is measured from.
    var position: () -> CLLocationCoordinate2D? = { nil }
    /// Brings the sheet down to its middle, so the map is in view.
    var onShowMap: () -> Void = { /* no-op default */ }
    /// Opens one of the walk's photographs, from a place's card.
    var onOpenPhoto: (HikePhoto) -> Void = { _ in /* no-op default */ }
    /// Opens *Add Place* at a spot the hiker pressed on the map.
    var onAddPlace: (HikePlaceSpot) -> Void = { _ in /* no-op default */ }

    private var filter: TrailPlaceFilter { around.finder.filter }

    var body: some View {
        // Measured against the walk's places, and then from the hiker and
        // sorted, only when a place or the origin has changed since the last
        // pass — see ``HikePlacesNearbySession``.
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

    /// Every row built whenever the list is: a plain `VStack` rather than a
    /// lazy one, because the side panel stands as tall as what the screen's
    /// scroll view scrolls — see ``SidePanelFit`` — and a lazy stack's
    /// height is an estimate until its rows have been built. The list is
    /// built when what it shows changes, and not on the sheet's own passes —
    /// see `HikePlacesNearbyView+Equatable.swift`.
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

    /// The frame around the walk and the hiker, asked about once. Back from
    /// a screen pushed over this one — *Add Place*, or a photograph — which
    /// took the claim and with it cancelled anything out, the map stays where
    /// the hiker left it, and only a search that never answered is asked
    /// again. A turn of the phone, which builds this screen again in the other
    /// host on the same session, comes back the same way.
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
        // hiker instead — see ``PlacesNearbyEntry``.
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
    /// or when it never answered. Switching a kind off only filters what was
    /// already found.
    private func askAgainIfOwed() {
        let isSearching = around.finder.isSearching
        if let area = session.asked.owed(showing: filter.shown, isSearching: isSearching) { ask(area) }
    }
}

/// What *Places Nearby* has asked the finder, and whether it has answered.
///
/// The kinds are the ones of the last request the finder *took*, not the last
/// one tried: the first search goes out the moment the screen opens, and a
/// kind switched on while it is out is refused. Recording that refusal as
/// asked would never ask for the kind at all.
struct PlacesNearbySearch: Equatable {
    /// The area last asked about — the frame, the pill or *Try Again* —
    /// whether or not the finder took it.
    private(set) var area: CommunitySearchArea?
    /// The kinds of the last request the finder took. Empty until it takes
    /// one, so the first kind switched on asks.
    private(set) var symbols: Set<TrailPlaceSymbol> = []
    /// Whether that request has answered.
    private(set) var isAnswered = false

    /// Whether the screen has asked anything yet — framed the map and asked
    /// about it, which it does once.
    var hasAsked: Bool { area != nil }

    /// The area to ask again as the screen comes back, if the last request
    /// never answered: a screen pushed over this one takes the map's claim,
    /// and giving it up cancels the search that is out.
    var interrupted: CommunitySearchArea? { isAnswered ? nil : area }

    /// The area to ask again when `shown` holds a kind the last request the
    /// finder took left out.
    func widened(showing shown: Set<TrailPlaceSymbol>) -> CommunitySearchArea? {
        shown.isSubset(of: symbols) ? nil : area
    }

    /// The area to ask again now that `shown` are the kinds switched on: one a
    /// kind was left out of, or one whose request was cut off. A screen come
    /// back to with every kind off cannot ask for that one then, so the first
    /// kind switched on does.
    func owed(showing shown: Set<TrailPlaceSymbol>, isSearching: Bool) -> CommunitySearchArea? {
        guard !shown.isEmpty else { return nil }
        return widened(showing: shown) ?? (isSearching ? nil : interrupted)
    }

    /// Records asking about `area` for `symbols`. Only the area is kept when
    /// the finder refused — one already out, or every kind switched off.
    mutating func ask(_ area: CommunitySearchArea, for symbols: Set<TrailPlaceSymbol>, isTaken: Bool) {
        self.area = area
        guard isTaken else { return }
        self.symbols = symbols
        isAnswered = false
    }

    /// Records that the request out has answered, with the kinds `shown`
    /// as it landed. The finder drops a kind switched off while it was out —
    /// see ``TrailPointFinder`` — so switching it back on must ask again.
    mutating func answer(keeping shown: Set<TrailPlaceSymbol>) {
        isAnswered = true
        symbols.formIntersection(shown)
    }
}

/// One row of *Places Nearby*: a place, whether the walk has it, and how far
/// it is from the hiker.
struct PlacesNearbyEntry: Identifiable, Equatable {
    let entry: TrailPlaceAroundEntry
    /// `nil` only before anything has been asked, when there is no origin.
    let meters: Double?

    var id: UUID { entry.id }

    /// The walk's own places and the found ones not on it, nearest first.
    ///
    /// Nearest to the hiker rather than along a line, because there is no
    /// line yet — and the nearest is what a hiker looking around is asking
    /// about. Places as far away keep the order they came in, the walk's own
    /// first, because `sorted(by:)` is stable — and with no origin that is
    /// every place, so the list is the order it came in.
    static func sorted(
        held: [TrailPlaceRow],
        candidates: [TrailPlaceRow],
        from origin: CLLocationCoordinate2D?
    ) -> [Self] {
        let entries = held.map { TrailPlaceAroundEntry(row: $0, isAdded: true) }
            + candidates.map { TrailPlaceAroundEntry(row: $0, isAdded: false) }
        // Measured once each before the sort, rather than in the comparator,
        // which would measure every place again on every comparison.
        let measured = entries.map { entry in
            Self(
                entry: entry,
                meters: origin.map { RouteGeometry.distanceMeters(from: $0, to: entry.row.place.clCoordinate) }
            )
        }
        return measured.sorted { ($0.meters ?? .infinity) < ($1.meters ?? .infinity) }
    }
}

/// What the last search has to say, over the list.
///
/// Its own view because it reads the finder, whose area moves every time the
/// map settles: a pan should redraw this line and not the list under it.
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
