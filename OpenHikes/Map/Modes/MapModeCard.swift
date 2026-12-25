//
//  MapModeCard.swift
//  OpenHikes
//
//  One choice on *Map Modes*: a picture with its name under it. The maps and
//  the *Hiking Routes* pair share it, so the two rows read as one sheet of
//  choices rather than two designs.
//

import SwiftUI

struct MapModeCard<Thumbnail: View>: View {
    let title: Text
    let isSelected: Bool
    let identifier: String
    let action: () -> Void
    /// Hides itself from VoiceOver, which reads the name.
    @ViewBuilder let thumbnail: Thumbnail

    @ScaledMetric(relativeTo: .caption) private var side = MapModeThumbnailFrame.side

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                thumbnail
                    .frame(width: side, height: side)
                    .modifier(MapModeThumbnailFrame(isSelected: isSelected))
                title
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .multilineTextAlignment(.center)
                    .lineLimit(MapModeThumbnailFrame.nameLines)
            }
            .frame(width: MapModeThumbnailFrame.width(around: side))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
