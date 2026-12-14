//
//  WalkSharePhotoStrip.swift
//  OpenHikes
//
//  The pictures a share card can be drawn on, in a strip beside the card: the
//  trail's map, the hike's own photographs, and the photo library.
//
//  Beside the card rather than on a screen before it, because a picture can
//  only be judged with the card on it. Choosing was a screen of thumbnails,
//  and every second thought was Back, the grid, a load and the editor again;
//  here it is one tap, and the card keeps the picture it has until the new
//  one lands.
//

import Algorithms
import OpenHikesData
import PhotosUI
import SwiftUI

struct WalkSharePhotoStrip: View {
    let model: WalkShareEditorModel
    /// The hike's photographs worth offering, the walk's own first — see
    /// ``WalkShareFlow/offered(_:walkedFrom:to:)``.
    let photos: [HikePhoto]
    let store: HikePhotoStore
    /// Down the side of a wide window rather than along the bottom of a
    /// tall one.
    let isUpright: Bool

    @State private var pickedItem: PhotosPickerItem?
    @State private var isPickingFromLibrary = false

    static let tileSide: CGFloat = 56
    static let cornerRadius: CGFloat = 10
    /// How bright the library's tile is on the black it stands on.
    static let plainTileOpacity: CGFloat = 0.16
    /// How dark the veil over a tile is while its picture is on its way.
    static let loadingVeilOpacity: CGFloat = 0.45
    static let chosenRingWidth: CGFloat = 2.5
    private static let spacing: CGFloat = 8
    private static let padding: CGFloat = 12

    var body: some View {
        Group {
            if isUpright {
                ScrollView(.vertical) {
                    LazyVStack(spacing: Self.spacing) { tiles }
                        .padding(Self.padding)
                }
                .frame(width: Self.tileSide + Self.padding * 2)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Self.spacing) { tiles }
                        .padding(Self.padding)
                }
                .frame(height: Self.tileSide + Self.padding * 2)
            }
        }
        .scrollIndicators(.hidden)
        .photosPicker(
            isPresented: $isPickingFromLibrary,
            selection: $pickedItem,
            matching: .images,
            photoLibrary: .shared()
        )
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            pickedItem = nil
            Task {
                await model.show(.library) { await WalkSharePictureLoading.image(from: item) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("walk-share-pictures")
    }

    @ViewBuilder private var tiles: some View {
        Button {
            Task { await model.showMap() }
        } label: {
            WalkShareStripTile(source: .map, model: model) {
                WalkSharePlainLayer(tint: model.card.tint)
                Image(systemName: "map.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Map")
        .accessibilityIdentifier("walk-share-map")

        ForEach(photos.indexed(), id: \.element.id) { index, photo in
            Button {
                Task {
                    await model.show(.photo(photo.id)) {
                        await WalkSharePictureLoading.image(of: photo, in: store)
                    }
                }
            } label: {
                WalkShareStripTile(source: .photo(photo.id), model: model) {
                    HikePhotoThumbnail(
                        photo: photo,
                        store: store,
                        size: Self.tileSide,
                        cornerRadius: Self.cornerRadius,
                        label: String(localized: "Photo \(index + 1)")
                    )
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("walk-share-photo-\(index)")
        }

        // A button that raises the picker, rather than a `PhotosPicker`, whose
        // label is a `@Sendable` closure the tile cannot be built in under
        // Swift 6.3, which CodeQL compiles with.
        Button {
            isPickingFromLibrary = true
        } label: {
            WalkShareStripTile(source: .library, model: model) {
                Color.white.opacity(Self.plainTileOpacity)
                Image(systemName: "photo.on.rectangle")
                    .font(.title3)
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose from Library")
        .accessibilityIdentifier("walk-share-library")
    }
}

/// One picture in the strip: ringed while the card is on it, and turning
/// while it is on its way.
///
/// A view of its own so that a choice landing redraws the tiles and not the
/// strip around them.
private struct WalkShareStripTile<Content: View>: View {
    let source: WalkSharePictureSource
    let model: WalkShareEditorModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        let isChosen = model.pictureSource == source
        let isLoading = model.loadingSource == source
        let shape = RoundedRectangle(cornerRadius: WalkSharePhotoStrip.cornerRadius)
        ZStack {
            content()
            if isLoading {
                Color.black.opacity(WalkSharePhotoStrip.loadingVeilOpacity)
                ProgressView()
                    .tint(.white)
            }
        }
        .frame(width: WalkSharePhotoStrip.tileSide, height: WalkSharePhotoStrip.tileSide)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(.white.opacity(isChosen ? 1 : 0), lineWidth: WalkSharePhotoStrip.chosenRingWidth)
        }
        .contentShape(.rect)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// How a chosen picture is read, for the strip and for the picture a card
/// opens on.
enum WalkSharePictureLoading {
    /// One of the hike's own photographs at the size its screen shows it,
    /// or `nil` for one this device has no file for.
    static func image(of photo: HikePhoto, in store: HikePhotoStore) async -> PhotoImage? {
        guard case .ready(let loaded) = await HikePhotoLoader.display(for: photo, in: store) else { return nil }
        return loaded.image
    }

    /// A picked photograph at the size the store keeps its own, upright. One
    /// still in iCloud can take a long time to arrive.
    static func image(from item: PhotosPickerItem) async -> PhotoImage? {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        return await decode(data)
    }

    @concurrent
    private static func decode(_ data: Data) async -> PhotoImage? {
        PhotoDownsampling.image(from: data, maxPixelSize: HikePhotoStore.displayMaxPixelSize)
            .map { PhotoImage(cgImage: $0) }
    }
}
