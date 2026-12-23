//
//  GlassButtonStyle.swift
//  OpenHikes
//
//  The Liquid Glass counterparts of `.bordered` and `.borderedProminent`,
//  which a standard control in this app is drawn as. Below iOS 26, and on
//  visionOS, where neither style is available, they are the bordered styles.
//
//  For a glass *surface* rather than a control, see `LiquidGlass.swift`.
//

import SwiftUI

extension View {
    func glassButtonStyle() -> some View {
        #if os(visionOS)
        return buttonStyle(.bordered)
        #else
        if #available(iOS 26.0, *) {
            return buttonStyle(.glass)
        } else {
            return buttonStyle(.bordered)
        }
        #endif
    }

    /// The call to action in its context. Honours an enclosing `.tint()`.
    func prominentGlassButtonStyle() -> some View {
        #if os(visionOS)
        return buttonStyle(.borderedProminent)
        #else
        if #available(iOS 26.0, *) {
            return buttonStyle(.glassProminent)
        } else {
            return buttonStyle(.borderedProminent)
        }
        #endif
    }

    /// A section's own "go and find more" action, such as *Places Around
    /// Trail*. A capsule rather than a borderless row, because the rows above
    /// it open something and this starts something. Neither full width nor
    /// prominent, which in Apple Maps belong to the card's main actions.
    func sectionActionButtonStyle() -> some View {
        font(.subheadline).glassButtonStyle()
    }
}
