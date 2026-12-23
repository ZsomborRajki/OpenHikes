//
//  ProIconGallery.swift
//  OpenHikes
//
//  The icons OpenHikes Pro unlocks, as its screen shows them, and one icon as
//  the Home Screen cuts it.
//

import SwiftUI

struct ProIconGallery: View {
    private static let iconSize: CGFloat = 48
    private static let spacing: CGFloat = 8

    var body: some View {
        // One line at every width: the icons shrink on a narrow phone.
        HStack(spacing: Self.spacing) {
            ForEach(AppIconChoice.proIcons) { icon in
                AppIconImage(icon: icon)
                    .frame(maxWidth: Self.iconSize)
            }
        }
        // One element that names them: the pictures say nothing by themselves.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppIconChoice.proIcons.map(\.title).formatted(.list(type: .and)))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("pro-icons")
    }
}

/// An icon with the corners the Home Screen gives it, as wide as its frame.
struct AppIconImage: View {
    let icon: AppIconChoice

    private static let edgeOpacity = 0.15

    var body: some View {
        Image(icon.preview)
            .resizable()
            .aspectRatio(1, contentMode: .fit)
            // The standard icon is near black, and has no edge on a dark row
            // without one. The clip leaves the inner half of the line.
            .overlay(AppIconShape().stroke(.primary.opacity(Self.edgeOpacity), lineWidth: 1))
            .clipShape(AppIconShape())
            .accessibilityHidden(true)
    }
}

nonisolated private struct AppIconShape: Shape {
    /// The system's own proportion of an icon's corner to its side.
    private static let cornerRatio: CGFloat = 0.2237

    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: rect.width * Self.cornerRatio, style: .continuous)
    }
}

#Preview {
    ProIconGallery()
        .padding()
}
