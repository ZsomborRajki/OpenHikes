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
    let settings: StoredSettings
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

    var body: some View {
        // The ring and the summary follow the provider the map resolved the stored id to.
        let selected = TileProvider.provider(id: settings.tileProviderID)
        VStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Self.cardSpacing) {
                        ForEach(TileProvider.all) { provider in
                            MapStyleCard(
                                provider: provider,
                                frame: frame,
                                isSelected: provider.id == selected.id,
                                settings: settings
                            )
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
}

private struct MapStyleCard: View {
    let provider: TileProvider
    let frame: TilePreviewFrame?
    let isSelected: Bool
    /// Capture the action here. A fresh closure from the picker would rebuild
    /// every preview when only two selection rings change.
    let settings: StoredSettings

    @Environment(\.colorScheme) private var colorScheme
    /// The card's own side, which the preview is drawn at.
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
        MapModeCard(
            title: Text(provider.name),
            isSelected: isSelected,
            identifier: "provider-row-\(provider.id)"
        ) {
            settings.chooseMap(provider)
        } thumbnail: {
            thumbnail
        }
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
        showUnlessCancelled(await renderer.image(for: source, in: frame, style: style, side: side)) { image in
            preview = image
            hasAnswered = true
        }
    }
}
