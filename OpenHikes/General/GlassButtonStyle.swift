//
//  GlassButtonStyle.swift
//  OpenHikes
//
//  The Liquid Glass counterparts of `.bordered` and `.borderedProminent`,
//  which a standard control in this app is drawn as. Below iOS 26, they
//  are the bordered styles.
//
//  For a glass *surface* rather than a control, see `LiquidGlass.swift`.
//

import SwiftUI

extension View {
    func glassButtonStyle() -> some View {
        if #available(iOS 26.0, *) {
            return buttonStyle(.glass)
        } else {
            return buttonStyle(.bordered)
        }
    }

    /// The call to action in its context. Honours an enclosing `.tint()`.
    func prominentGlassButtonStyle() -> some View {
        if #available(iOS 26.0, *) {
            return buttonStyle(.glassProminent)
        } else {
            return buttonStyle(.borderedProminent)
        }
    }

    /// A section's own "go and find more" action, such as *Places Around
    /// Trail*. A capsule rather than a borderless row, because the rows above
    /// it open something and this starts something. Neither full width nor
    /// prominent, which in Apple Maps belong to the card's main actions.
    func sectionActionButtonStyle() -> some View {
        font(.subheadline).glassButtonStyle()
    }
}
