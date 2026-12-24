//
//  PlacesAroundScreen.swift
//  OpenHikes
//
//  What *Places Around Trail* and *Places Nearby* share: a list over the map of
//  what OpenStreetMap has around a hike, a card over the sheet for any place,
//  and a press on the map for a place of the hiker's own. What the two ask
//  about is theirs: ``HikePlacesAroundView`` a line, and
//  ``HikePlacesNearbyView`` a frame around the hiker.
//

import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

struct PlacesAroundScreen<Content: View>: View {
    let hike: Hike
    /// The hike's line, or `nil` on *Places Nearby*, whose draft has no line
    /// yet.
    let line: ShownLine?
    let around: TrailPlacesAround
    let mapController: MapController
    let placePins: TrailPlacePinController?
    let photoPins: PhotoMapPinController?
    let search: HikePlacesAroundSearch
    /// The found places not on the hike, drawn on the map as pale pins.
    let candidates: [TrailPlaceRow]
    /// Brings the sheet down to its middle, so the map is in view.
    let onShowMap: () -> Void
    let onOpenPhoto: (HikePhoto) -> Void
    let onAddPlace: (HikePlaceSpot) -> Void
    /// What the screen asks as it comes up, once it holds the map.
    let onAttach: () -> Void
    let onSearchArea: () -> Void
    /// What to do with an answer from the finder, while the hike is still in
    /// the store: *Search This Area*'s, and on *Places Nearby* its first
    /// question's and *Try Again*'s too.
    let onFound: ([TrailPlace]) -> Void
    @ViewBuilder let content: (PlacesAroundRows) -> Content

    @Environment(\.modelContext) private var modelContext
    @State private var token: Int?
    /// Set when an add was refused. The screen stays as it was, so ⊕ again is
    /// the retry.
    @State private var refusal: HikePlaceRefusal?

    var body: some View {
        @Bindable var search = search
        ScrollView {
            content(PlacesAroundRows(open: open, add: add))
                .padding()
        }
        .softScrollEdgeEffect(for: .top)
        .fitsSidePanel()
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // The hike's own places stay on the map beside the pale ones, and a tap
        // on one opens its card and not its screen.
        .background(HikePlacePinClaim(hike: hike, controller: placePins, line: line, onOpen: select))
        .onAppear(perform: attach)
        .onDisappear(perform: detach)
        .onChange(of: candidates, initial: true) { _, rows in
            if let token { around.show(rows, token: token) }
        }
        .sheet(isPresented: $search.selection.isPresent()) {
            HikePlaceAroundCard(
                search: search,
                hike: hike,
                line: line,
                placeRows: placePins?.placeRows,
                photoPins: photoPins,
                onAdd: add,
                onOpenPhoto: onOpenPhoto
            )
        }
        .hikePlaceRefusalAlert($refusal)
    }

    private func attach() {
        token = around.attach(TrailPlacesAround.Handlers(
            select: select,
            searchArea: onSearchArea,
            dropPin: { coordinate in
                onAddPlace(HikePlaceSpot(coordinate))
            }
        ))
        around.finder.onFound { [hike, onFound] places in
            guard hike.isAttached else { return }
            onFound(places)
        }
        if let token { around.show(candidates, token: token) }
        onShowMap()
        onAttach()
    }

    /// Gives the map back, unless another screen has claimed it since, and
    /// leaves the search to answer. A turn of the phone and a screen pushed
    /// over this one take it down too, and this copy goes before the new one
    /// comes up, so a turn cannot be told from Back. ``SheetPresentation``
    /// withdraws what is out when the screen is popped.
    private func detach() {
        guard let token else { return }
        self.token = nil
        around.detach(token: token)
    }

    private func open(_ entry: TrailPlaceAroundEntry) {
        select(entry.id)
        mapController.showPhotoSpot(entry.row.place.clCoordinate)
    }

    /// Opens a place's card, and brings the map into view with it.
    private func select(_ id: UUID) {
        search.selection = id
        onShowMap()
    }

    private func add(_ id: UUID) {
        do throws(HikePlaceRefusal) {
            if try search.add(id, to: hike, in: modelContext) {
                HapticMoment.targetHit.play()
            }
        } catch {
            refusal = error
        }
    }
}

struct PlacesAroundRows {
    let open: (TrailPlaceAroundEntry) -> Void
    let add: (UUID) -> Void

    /// The row for `entry`: see ``TrailPlaceAroundRow/distanceMeters``.
    func row(_ entry: TrailPlaceAroundEntry, distanceMeters: Double? = nil) -> TrailPlaceAroundRow {
        TrailPlaceAroundRow(
            entry: entry,
            distanceMeters: distanceMeters,
            onOpen: { open(entry) },
            onAdd: { add(entry.id) }
        )
    }
}

// MARK: - What a search has to say

struct PlacesSearchingRow: View {
    let title: LocalizedStringKey
    let identifier: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(title)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

/// A search with no answer, and nothing on the list to show instead.
struct PlacesSearchFailedView: View {
    let outage: CuratedTrailOutage
    let onRetry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t Search", systemImage: "exclamationmark.triangle")
        } description: {
            Text(TrailPointNotice.outage(outage).caption.text)
        } actions: {
            // A glass button, because a bare text button here is a 64 × 18 pt
            // target.
            Button("Try Again", action: onRetry)
                .glassButtonStyle()
        }
    }
}

/// The same refusal over a list that has places on it.
struct PlacesSearchOutageRow: View {
    let outage: CuratedTrailOutage

    var body: some View {
        Label(TrailPointNotice.outage(outage).caption.text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(.orange)
    }
}

struct PlacesNothingMappedView: View {
    let description: LocalizedStringKey

    var body: some View {
        ContentUnavailableView("Nothing Mapped", systemImage: "mappin.slash", description: Text(description))
    }
}
