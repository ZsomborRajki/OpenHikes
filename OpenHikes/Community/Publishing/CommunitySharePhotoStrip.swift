//
//  CommunitySharePhotoStrip.swift
//  OpenHikes
//
//  The row of the hiker's own photographs, each one a tap away from being left
//  out, drawn by both send forms. The same tap has to mean the same thing on
//  both:
//
//  - **Everything is included to begin with**, or hikes would be published
//    without photographs whenever somebody did not notice the strip. The
//    exception is a picture already sent (``CommunityPhotoShareSheet``).
//  - **A struck-off tile stays, faded**, because it is its own undo. The
//    reviewer's strip does the same.
//  - **The order is ``CommunityPublisher/shareablePhotos(of:)``'s**, the
//    upload's, so the ones that fit under the cap come first.
//  - **A ticked tile the cap holds back looks different**, because it will not
//    go (``CommunitySharePhotoChoices``).
//
//  A tap is always the toggle. *View Photos* and each tile's menu open
//  ``CommunitySharePhotoViewer``.
//

import OpenHikesData
import SwiftUI

/// The photographs a hiker is about to send, and which of them are going.
struct CommunitySharePhotoStrip: View {
    /// How far a struck-off picture fades.
    private static let excludedTileOpacity: Double = 0.4

    /// Every picture the form offers, the struck-off ones included, and which
    /// of them go.
    let choices: CommunitySharePhotoChoices
    /// Which of them are out, by id, because the list is read again on every
    /// pass and an index would follow whatever moved into its place.
    @Binding var excluded: Set<UUID>
    /// Where the photo files are.
    var store: HikePhotoStore = .shared
    /// Whether the form is mid-send, when the strip takes no taps.
    var isSending = false
    /// Opens the full-screen gallery at a photograph, or `nil` where there is
    /// nowhere to push it.
    var onView: ((UUID) -> Void)?

    var body: some View {
        if let first = choices.photos.first {
            strip
            if let onView {
                Button {
                    onView(first.id)
                } label: {
                    Label("View Photos", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .accessibilityIdentifier("community-share-view-photos")
            }
        }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Lazy, or every tile starts its decode at once.
            LazyHStack(spacing: PhotoTileMetrics.spacing) {
                ForEach(choices.photos) { photo in
                    tile(photo, choice: choices.choice(for: photo))
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .disabled(isSending)
    }

    private func tile(_ photo: HikePhoto, choice: CommunitySharePhotoChoices.Choice) -> some View {
        Button {
            toggle(photo)
        } label: {
            HikePhotoThumbnail(
                photo: photo,
                store: store,
                size: PhotoTileMetrics.stripTileSize,
                cornerRadius: PhotoTileMetrics.cornerRadius,
                label: Self.label(for: photo, choice: choice, among: choices.photos.count)
            )
            .opacity(choice == .shared ? 1 : Self.excludedTileOpacity)
            .overlay(alignment: .topTrailing) {
                Self.glyph(for: choice)
                    .font(.title3)
                    .padding(4)
            }
            // Drawn whichever way the tick points: a copy of this one is
            // already in the public database.
            .overlay(alignment: .bottomLeading) {
                if photo.hasBeenSentToCommunity {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.footnote)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.secondary)
                        .padding(4)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let onView {
                Button("View", systemImage: "arrow.up.left.and.arrow.down.right") {
                    onView(photo.id)
                }
            }
        }
        // `-tile-`, because the count row answers to
        // `community-share-photo-count`, and a test looking for the first tile
        // by prefix would find that.
        .accessibilityIdentifier(
            photo.hasBeenSentToCommunity
                ? "community-share-photo-tile-sent-\(photo.id.uuidString)"
                : "community-share-photo-tile-\(photo.id.uuidString)"
        )
    }

    private func toggle(_ photo: HikePhoto) {
        Self.toggle(photo, in: &excluded)
    }

    /// Strikes a photograph off, or puts it back. Static, for
    /// ``CommunitySharePhotoViewer``.
    static func toggle(_ photo: HikePhoto, in excluded: inout Set<UUID>) {
        if excluded.contains(photo.id) {
            excluded.remove(photo.id)
        } else {
            excluded.insert(photo.id)
        }
    }

    /// The tick, shared with ``CommunitySharePhotoViewer``.
    static func glyph(for choice: CommunitySharePhotoChoices.Choice) -> some View {
        Image(systemName: symbol(for: choice))
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                choice == .shared ? Color.onAccent : Color.white,
                choice == .shared ? Color.accentColor : Color.secondary
            )
            // The control's label says it already.
            .accessibilityHidden(true)
    }

    /// The cap's state has a shape of its own, so that it is not told apart by
    /// tint alone.
    static func symbol(for choice: CommunitySharePhotoChoices.Choice) -> String {
        switch choice {
        case .shared: "checkmark.circle.fill"
        case .struckOff: "circle"
        case .overTheLimit: "minus.circle.fill"
        }
    }

    /// What a tile is called, with its state, which is drawn as a glyph and an
    /// opacity that a screen reader cannot see.
    static func label(
        for photo: HikePhoto,
        choice: CommunitySharePhotoChoices.Choice,
        among total: Int
    ) -> String {
        let place = String(localized: "Photo, \(total) in this hike")
        let limit = CommunityPublisher.maximumPhotos
        guard !photo.hasBeenSentToCommunity else {
            // With the reason, because a tile the form struck off looks like
            // one the hiker did.
            return switch choice {
            case .shared: String(localized: "\(place), already sent, shared again")
            case .struckOff: String(localized: "\(place), already sent, not shared again")
            case .overTheLimit:
                String(localized: "\(place), already sent, over the limit of \(limit), not shared again")
            }
        }
        return switch choice {
        case .shared: String(localized: "\(place), shared")
        case .struckOff: String(localized: "\(place), not shared")
        case .overTheLimit: String(localized: "\(place), over the limit of \(limit), not shared")
        }
    }
}
