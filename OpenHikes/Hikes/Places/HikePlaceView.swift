//
//  HikePlaceView.swift
//  OpenHikes
//
//  One of a saved hike's places, on its own screen, built from
//  `TrailPlaceCardParts.swift`. What the hiker may change is
//  ``TrailPlace/isHikersOwn``'s: photographs on every place, and the name, kind
//  and note of their own. A removed place's photographs go back to the hike's
//  gallery.
//
//  The screen claims the map's camera pill with its place
//  (``PhotoCaptureController/Subject/placeID``), and its two photo buttons ask
//  the pill's own questions, so every photograph is filed by one path.
//

import Algorithms
import OpenHikesData
import SwiftData
import SwiftUI

struct HikePlaceView: View {
    let hike: Hike
    let placeID: UUID
    /// The hike's line, usually read already by the screen under this one: see
    /// ``ShownLine``.
    let line: ShownLine
    let mapController: MapController
    var photoCapture: PhotoCaptureController?
    var photoPins: PhotoMapPinController?
    var placePins: TrailPlacePinController?
    var store: HikePhotoStore = .shared
    /// Collapses the sheet so the place is in view when the map frames it.
    var onShowOnMap: () -> Void = { /* no-op default */ }
    var onOpenPhoto: (HikePhoto) -> Void = { _ in /* no-op default */ }
    var onOpenPlace: (UUID) -> Void = { _ in /* no-op default */ }

    @Environment(\.modelContext) private var modelContext
    @State private var isEditing = false
    @State private var isConfirmingRemoval = false
    /// Set when *Remove*'s save was refused. The place is back on the screen,
    /// so removing again is the retry.
    @State private var refusal: HikePlaceRefusal?

    var body: some View {
        Group {
            if let card = HikePlaceCard(hike: hike, placeID: placeID, on: line, preparedBy: placePins?.placeRows) {
                content(card)
            } else {
                // Removed here, or on another device while this was open.
                DismissOnAppear()
            }
        }
        .navigationTitle(Text("Place"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // Every place of the trail stays on the map while one of them is open.
        .trailPlacePins(
            placePins,
            rows: hike.orderedPlaces(on: line, preparedBy: placePins?.placeRows),
            onOpen: onOpenPlace
        )
    }

    private func content(_ card: HikePlaceCard) -> some View {
        let photos = hike.photos(ofPlace: placeID)
        return ScrollView {
            VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
                header(card)
                actions(card)
                if !card.note.isEmpty {
                    Text(card.note)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("hike-place-note")
                }
                HikePlacePhotoStrip(
                    photos: photos,
                    store: store,
                    onOpen: onOpenPhoto
                )
                TrailPlaceFactsAndLocation(
                    facts: card.facts,
                    coordinate: card.coordinate,
                    openStreetMapURL: card.openStreetMapURL,
                    wikidataItem: card.wikidataItem
                )
                removeButton
            }
            .padding()
        }
        .softScrollEdgeEffect(for: .top)
        .fitsSidePanel()
        .toolbar {
            if card.isEditable {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit", systemImage: "pencil") { isEditing = true }
                        .accessibilityIdentifier("hike-place-edit")
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            HikePlaceEditor(place: card.place, onSave: edit)
        }
        .confirmationDialog(
            "Remove \(card.title)?",
            isPresented: $isConfirmingRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove Place", role: .destructive) { remove() }
                .accessibilityIdentifier("hike-place-remove-confirm")
        } message: {
            Text("Its photos stay in this hike’s gallery.")
        }
        .hikePlaceRefusalAlert($refusal)
        // A photograph taken now is of this place and pinned where it stands.
        .photoCaptureSubject(photoCapture, for: hike, place: placeID) { _ in card.coordinate }
        .photoMapPins(photoPins, photos: .place(placeID, photos, of: hike)) { photoID in
            guard let photo = hike.photos.first(where: { $0.id == photoID }) else { return }
            onOpenPhoto(photo)
        }
        .accessibilityIdentifier("hike-place-screen")
    }

    private func header(_ card: HikePlaceCard) -> some View {
        PlaceCardHeader {
            TrailPlaceBadge(systemImage: card.systemImage, tint: card.tint)
        } title: {
            Text(card.title)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("hike-place-title")
        } subtitle: {
            Text([card.subtitle, card.provenance].compacted().joined(separator: " · "))
        }
    }

    private func actions(_ card: HikePlaceCard) -> some View {
        TrailPlaceActions {
            TrailPlacePhotoButtons(
                cameraIdentifier: "hike-place-camera",
                libraryIdentifier: "hike-place-library",
                onCamera: { photoCapture?.requestCamera() },
                onLibrary: { photoCapture?.requestLibrary() }
            )
            Button {
                onShowOnMap()
                mapController.showPhotoSpot(card.coordinate)
            } label: {
                Label("Show on Map", systemImage: "map")
                    .labelStyle(TrailPlaceActionLabelStyle())
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("hike-place-show-on-map")
            ShareLink(
                item: TrailPlaceCoordinates.mapsURL(card.coordinate, named: card.title),
                subject: Text(card.title),
                message: Text([card.title, TrailPlaceCoordinates.text(card.coordinate)].joined(separator: "\n"))
            ) {
                Label("Share", systemImage: "square.and.arrow.up")
                    .labelStyle(TrailPlaceActionLabelStyle())
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("hike-place-share")
        }
    }

    private var removeButton: some View {
        Button("Remove Place", systemImage: "trash", role: .destructive) {
            isConfirmingRemoval = true
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .accessibilityIdentifier("hike-place-remove")
    }

    /// Saves the editor's answers. A refusal is the editor's to show.
    private func edit(name: String, symbol: TrailPlaceSymbol?, note: String) throws(HikePlaceRefusal) {
        try HikePlaceChange.edit(id: placeID, on: hike, name: name, symbol: symbol, note: note, in: modelContext)
    }

    /// Takes the place off the hike. The screen closes itself once the card has
    /// nothing to show, and never here as well, which would pop the screen
    /// underneath too. A refused save puts the place back first, so the screen
    /// stays open.
    private func remove() {
        do throws(HikePlaceRefusal) {
            try HikePlaceChange.remove(id: placeID, from: hike, in: modelContext)
        } catch {
            refusal = error
        }
    }
}

/// The photographs filed under one place. Its own view, so the thumbnails'
/// decodes belong to it and not to the whole screen.
struct HikePlacePhotoStrip: View {
    let photos: [HikePhoto]
    let store: HikePhotoStore
    let onOpen: (HikePhoto) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Photos")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if photos.isEmpty {
                Text("No photos of this place yet. Take one here, or add some from your library.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: PhotoTileMetrics.spacing) {
                        ForEach(photos.indexed(), id: \.element.id) { index, photo in
                            Button { onOpen(photo) } label: {
                                HikePhotoThumbnail(
                                    photo: photo,
                                    store: store,
                                    size: PhotoTileMetrics.stripTileSize,
                                    cornerRadius: PhotoTileMetrics.cornerRadius,
                                    label: String(localized: "Photo \(index + 1) of \(photos.count)")
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .followsPhotoGallery { $0.hikePhotoID }
                .accessibilityIdentifier("hike-place-photos")
            }
        }
    }
}
