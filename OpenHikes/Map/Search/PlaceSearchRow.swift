//
//  PlaceSearchRow.swift
//  OpenHikes
//
//  One row of a place search, as Apple Maps draws one. The map sheet's search
//  and the trail maker's stop search share it, for their results and for the
//  list's own actions, such as *Search Maps for "…"*.
//

import SwiftUI

struct PlaceSearchRow<Accessory: View>: View {
    let systemImage: String
    let title: String
    /// The address. Not drawn when it is empty.
    let subtitle: String
    var glyphFont: Font = .title2
    /// Secondary for a result, and the tint for an action of the list's own
    /// that can be taken.
    var glyphStyle = AnyShapeStyle(.secondary)
    /// Secondary for a row that cannot be used yet.
    var titleStyle = HierarchicalShapeStyle.primary
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(glyphFont)
                .foregroundStyle(glyphStyle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(titleStyle)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            accessory
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension PlaceSearchRow where Accessory == EmptyView {
    init(
        systemImage: String,
        title: String,
        subtitle: String,
        glyphFont: Font = .title2,
        glyphStyle: AnyShapeStyle = AnyShapeStyle(.secondary),
        titleStyle: HierarchicalShapeStyle = .primary
    ) {
        self.init(
            systemImage: systemImage,
            title: title,
            subtitle: subtitle,
            glyphFont: glyphFont,
            glyphStyle: glyphStyle,
            titleStyle: titleStyle
        ) {
            EmptyView()
        }
    }
}
