//
//  ProIconGallery.swift
//  OpenHikes
//
//  The icons OpenHikes Pro unlocks, as its screen shows them, and one icon as
//  the Home Screen cuts it.
//

import SwiftUI

struct ProIconGallery: View {
    private static let iconSize: CGFloat = 60
    private static let spacing: CGFloat = 14

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Self.iconSize), spacing: Self.spacing, alignment: .leading)],
            alignment: .leading,
            spacing: Self.spacing
        ) {
            ForEach(AppIconChoice.proIcons) { icon in
                AppIconImage(icon: icon, size: Self.iconSize)
            }
        }
        // One element that names them: the pictures say nothing by themselves.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppIconChoice.proIcons.map(\.title).formatted(.list(type: .and)))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("pro-icons")
    }
}

/// An icon with the corners the Home Screen gives it.
struct AppIconImage: View {
    let icon: AppIconChoice
    let size: CGFloat

    /// The system's own proportion of an icon's corner to its side.
    private static let cornerRatio: CGFloat = 0.2237
    private static let edgeOpacity = 0.15

    var body: some View {
        let corner = RoundedRectangle(cornerRadius: size * Self.cornerRatio, style: .continuous)
        Image(icon.preview)
            .resizable()
            .frame(width: size, height: size)
            .clipShape(corner)
            // The standard icon is near black, and has no edge on a dark row
            // without one.
            .overlay(corner.strokeBorder(.primary.opacity(Self.edgeOpacity), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

#Preview {
    ProIconGallery()
        .padding()
}
