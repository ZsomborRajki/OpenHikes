//
//  HikePlacesAroundView.swift
//  OpenHikes
//
//  *Places Around Trail*: what OpenStreetMap has mapped on and around a saved
//  hike, on the map and in a list, to add to it one place at a time.
//
//  Pushed and not raised as a sheet, because the map behind it is the point. A
//  tap on a pin or a row opens a card over the sheet (``HikePlaceAroundCard``),
//  and a press on the map adds a place of the hiker's own.
//

import OpenHikesData
import SwiftUI

struct HikePlacesAroundView: View {
    let hike: Hike
    /// The hike's line, which the screen under this one has read already: see
    /// ``ShownLine``.
    let line: ShownLine
    let around: TrailPlacesAround
    let mapController: MapController
    var placePins: TrailPlacePinController?
    var photoPins: PhotoMapPinController?
    /// What the screen has found: see ``HikePlacesAroundSearch``.
    let search: HikePlacesAroundSearch
    /// ``SheetPresentation/claimsFirstFraming(of:)``.
    let claimsFirstFraming: () -> Bool
    /// Brings the sheet down to its middle, so the map is in view.
    var onShowMap: () -> Void = { /* no-op default */ }
    var onOpenPhoto: (HikePhoto) -> Void = { _ in /* no-op default */ }
    var onAddPlace: (HikePlaceSpot) -> Void = { _ in /* no-op default */ }

    private var filter: TrailPlaceFilter { around.finder.filter }
    private var route: [RouteCoordinate] { line.current?.route ?? [] }

    var body: some View {
        let held = hike.orderedPlaces(on: line, preparedBy: placePins?.placeRows)
        let candidates = search.candidates(showing: filter.shown, held: held.map(\.place))
        let listing = TrailPlaceAroundListing(held: held, candidates: candidates)
        PlacesAroundScreen(
            hike: hike,
            line: line,
            around: around,
            mapController: mapController,
            placePins: placePins,
            photoPins: photoPins,
            search: search,
            candidates: candidates,
            onShowMap: onShowMap,
            onOpenPhoto: onOpenPhoto,
            onAddPlace: onAddPlace,
            onAttach: {
                // Frames nothing while the line is still to be read: the map
                // frames a hike itself as it first draws its line.
                if claimsFirstFraming() { mapController.fitToRoute() }
                searchIfNeeded()
            },
            onSearchArea: {
                around.finder.search(along: route, avoiding: hike.places)
            },
            onFound: { [search, line] places in
                search.receiveArea(places, along: line.current?.route ?? [])
            },
            content: { rows in
                VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
                    VStack(alignment: .leading, spacing: 12) {
                        TrailPlaceKindChips(filter: filter)
                        reachPicker
                    }
                    status(listing)
                    section("On This Trail", entries: listing.onTrail, rows: rows, identifier: "places-around-on-trail")
                    section("Nearby", entries: listing.nearby, rows: rows, identifier: "places-around-nearby")
                    footer
                }
            }
        )
        .navigationTitle(Text("Places Around Trail"))
        .onChange(of: search.reach) { searchIfNeeded() }
        .onChange(of: filter.hidden) { searchIfNeeded() }
        // The screen can be opened before its line has been read.
        .onChange(of: line.current != nil) { searchIfNeeded() }
        .accessibilityIdentifier("places-around-screen")
    }

    private var reachPicker: some View {
        @Bindable var search = search
        return Picker("Within", selection: $search.reach) {
            ForEach(TrailPlaceReach.choices) { reach in
                Text(reach.label)
                    .accessibilityLabel(reach.spokenLabel)
                    .tag(reach)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("places-around-reach")
    }

    /// Whether a kind is all a search is waiting for. A hike with no line has
    /// nothing to look around whatever is switched on.
    private var needsKind: Bool {
        around.finder.needsKind && line.current.map { HikePlacesAroundSearch.isSearchable($0.route) } ?? true
    }

    @ViewBuilder
    private func status(_ listing: TrailPlaceAroundListing) -> some View {
        if needsKind {
            TrailPlaceKindPrompt()
        } else {
            searchStatus(listing)
        }
    }

    @ViewBuilder
    private func searchStatus(_ listing: TrailPlaceAroundListing) -> some View {
        switch search.phase {
        case .idle:
            EmptyView()
        case .searching:
            PlacesSearchingRow(title: "Looking around the trail…", identifier: "places-around-searching")
        case .failed(let outage):
            PlacesSearchFailedView(outage: outage, onRetry: searchNow)
        case .found:
            if let outage = search.outage {
                PlacesSearchOutageRow(outage: outage)
            }
            if listing.isEmpty {
                PlacesNothingMappedView(
                    description: "OpenStreetMap has nothing of these kinds this close to the trail."
                )
            }
        }
    }

    @ViewBuilder
    private func section(
        _ title: LocalizedStringKey,
        entries: [TrailPlaceAroundEntry],
        rows: PlacesAroundRows,
        identifier: String
    ) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(entries) { entry in
                        rows.row(entry)
                        if entry.id != entries.last?.id { Divider() }
                    }
                }
                .placeCardGroup()
                .accessibilityIdentifier(identifier)
            }
        }
    }

    private var footer: some View {
        Text(
            """
            Places from OpenStreetMap. Press and hold the map to add a place \
            of your own anywhere, on the trail or off it.
            """
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    // MARK: - What the screen does

    private func searchIfNeeded() {
        guard search.needsSearch(showing: filter.shown) else { return }
        searchNow()
    }

    private func searchNow() {
        guard hike.isAttached else { return }
        search.ask(along: route, from: around.finder.source, showing: filter.shown)
    }
}

/// One place in the list, with ⊕ to add it or a tick for one the hike already
/// has.
struct TrailPlaceAroundRow: View {
    let entry: TrailPlaceAroundEntry
    /// How far the place is from the hiker, on *Places Nearby*. `nil` on
    /// *Places Around Trail*, whose row says how far along the trail it is.
    var distanceMeters: Double?
    let onOpen: () -> Void
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    TrailPlaceRowView(row: entry.row)
                    if let distanceMeters {
                        Text(HikeFormat.length(distanceMeters))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .accessibilityLabel(HikeFormat.spokenLength(distanceMeters))
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows the place’s card"))
            if entry.isAdded {
                PlaceOnHikeMark()
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("places-around-added")
            } else {
                Button(action: onAdd) {
                    Image(systemName: "plus.circle")
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel(Text("Add \(entry.row.place.displayName)"))
                .accessibilityIdentifier("places-around-add")
            }
        }
    }
}

/// The tick on a found place the hike already has.
struct PlaceOnHikeMark: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.title3)
            .foregroundStyle(.tint)
            .accessibilityLabel(Text("On this hike"))
    }
}
