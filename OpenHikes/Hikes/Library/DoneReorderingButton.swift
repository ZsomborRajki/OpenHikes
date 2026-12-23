//
//  DoneReorderingButton.swift
//  OpenHikes
//
//  The way out of a list's reorder mode, one for the library and the Community
//  list: while a list reorders, a row's tap is the `List`'s, so this is the
//  only way out.
//

import SwiftUI

struct DoneReorderingButton: View {
    let identifier: String
    let action: () -> Void

    var body: some View {
        // Not `Button(role: .confirm)`: with it, however it is drawn, the drag
        // in `HikeOrderUITests` lifts the row and never moves it.
        Button {
            withAnimation { action() }
        } label: {
            Label("Done Reordering", systemImage: "checkmark")
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.semibold))
                // Widened to a finger but left its own height. The full
                // `minimumTapTarget()` square keeps the bar at the sort menu's
                // height into reorder mode, and then that drag never moves the
                // row either.
                .frame(minWidth: AccessibilityMetrics.minimumTapTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityIdentifier(identifier)
    }
}
