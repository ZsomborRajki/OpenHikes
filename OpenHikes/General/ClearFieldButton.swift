//
//  ClearFieldButton.swift
//  OpenHikes
//
//  The ✕ at the end of a search field that empties it: the map sheet's, and
//  *Offline Maps*'.
//
//  A target of the size ``minimumTapTarget(_:)`` sets would make the field
//  taller the moment it held a character. So the glyph keeps its own room in
//  the row, drawing nothing there, and the button is laid over that room at
//  the full size: the target reaches into the field's padding, and the field
//  keeps its height.
//

import SwiftUI

struct ClearFieldButton: View {
    let identifier: String
    let action: () -> Void

    private static let symbol = "xmark.circle.fill"

    var body: some View {
        Image(systemName: Self.symbol)
            .hidden()
            .accessibilityHidden(true)
            .overlay {
                Button(action: action) {
                    Image(systemName: Self.symbol)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                        .minimumTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier(identifier)
            }
    }
}
