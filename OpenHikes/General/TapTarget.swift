//
//  TapTarget.swift
//  OpenHikes
//
//  Widens a glyph-only control's *target* without widening its glyph. Apple's
//  Human Interface Guidelines put the floor at 44pt, and
//  `performAccessibilityAudit`'s hit-region check enforces it.
//

import SwiftUI

extension View {
    /// Expands a control to the smallest size a finger can reliably hit,
    /// leaving whatever it draws centred and unchanged.
    func minimumTapTarget(
        _ size: CGFloat = AccessibilityMetrics.minimumTapTarget
    ) -> some View {
        frame(minWidth: size, minHeight: size)
            .contentShape(.rect)
    }
}

nonisolated enum AccessibilityMetrics {
    /// Human Interface Guidelines, "Buttons": the minimum tappable area.
    static let minimumTapTarget: CGFloat = 44
}
