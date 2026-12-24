//
//  MapStylePicker.swift
//  OpenHikes
//
//  The map choice on *Map Modes*: one card per entry of `TileProvider.all`, in
//  a row that scrolls sideways, each drawn from that source's own tiles over
//  the ground the hiker is standing on.
//

import SwiftUI
import UIKit

struct MapStylePicker: View {
    /// The provider the map is really drawing with, which the ring and the summary
    /// follow and not the stored id.
    let selected: TileProvider
    let onChoose: (TileProvider) -> Void
    /// Read once, in a task, for where to draw the cards, and never from a body.
    let locationManager: LocationManager

    /// `nil` until the task below has read a position, so no card fetches
    /// for ground it is about to abandon.
    @State private var frame: TilePreviewFrame?

    /// With ``MapStyleCard``'s side, three cards and part of a fourth fit a
    /// phone's row: the part is what says the row scrolls.
    private static let cardSpacing: CGFloat = 10
    private static let horizontalMargin: CGFloat = 16
    private static let summaryLines = 2
    /// Three lines for a map's name, because a dark terrain map's is three words in
    /// Greek, Polish and Russian, each too wide to share a line.
    static let nameLines = 3

    var body: some View {
        VStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Self.cardSpacing) {
                        ForEach(TileProvider.all) { provider in
                            card(for: provider)
                                .id(provider.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, Self.horizontalMargin, for: .scrollContent)
                // The selected card is not always one of the first three, and
                // a ring scrolled out of sight is a choice nobody can see.
                .onAppear { proxy.scrollTo(selected.id, anchor: .center) }
            }

            Text(selected.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                // Room for the longer summaries whichever is showing, so the sheet
                // does not change height at every tap.
                .lineLimit(Self.summaryLines...)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Self.horizontalMargin)
                .accessibilityIdentifier("map-style-summary")
        }
        .padding(.vertical, 12)
        .task {
            // Not followed: a card is a sample of a style.
            frame = TilePreviewFrame(
                around: locationManager.coordinate ?? TilePreviewFrame.fallbackCoordinate
            )
        }
    }

    private func card(for provider: TileProvider) -> some View {
        MapStyleCard(provider: provider, frame: frame, isSelected: provider.id == selected.id) {
            onChoose(provider)
        }
    }
}

private struct MapStyleCard: View {
    let provider: TileProvider
    let frame: TilePreviewFrame?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    /// Grows with Dynamic Type, so the name under it never outgrows the card.
    @ScaledMetric(relativeTo: .caption) private var side = MapModeThumbnailFrame.side
    @State private var preview: UIImage?
    /// Whether the last request has answered, so a card that cannot be drawn
    /// stops spinning and says so.
    @State private var hasAnswered = false

    /// What the preview depends on: the ground and the appearance.
    private struct Request: Hashable {
        let frame: TilePreviewFrame?
        let isDark: Bool
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                thumbnail
                    .frame(width: side, height: side)
                    .modifier(MapModeThumbnailFrame(isSelected: isSelected))

                Text(provider.name)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .multilineTextAlignment(.center)
                    .lineLimit(MapStylePicker.nameLines)
            }
            .frame(width: MapModeThumbnailFrame.width(around: side))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(provider.name)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("provider-row-\(provider.id)")
        .task(id: Request(frame: frame, isDark: colorScheme == .dark)) {
            await load()
        }
    }

    @ViewBuilder private var thumbnail: some View {
        if let preview {
            Image(uiImage: preview)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .accessibilityHidden(true)
        } else {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    if hasAnswered {
                        Image(systemName: "map")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                }
                .accessibilityHidden(true)
        }
    }

    private func load() async {
        guard let frame else { return }
        let renderer = TilePreviewRenderer.shared
        let source = TilePreviewSource(provider)
        let style: UIUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        // Shown at once, because drawing it again can wait on the network.
        if let last = renderer.lastImage(for: source, in: frame, style: style, side: side) { preview = last }
        let image = await renderer.image(for: source, in: frame, style: style, side: side)
        guard !Task.isCancelled else { return }
        preview = image
        hasAnswered = true
    }
}
