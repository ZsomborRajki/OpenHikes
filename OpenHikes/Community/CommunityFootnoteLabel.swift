//
//  CommunityFootnoteLabel.swift
//  OpenHikes
//

import SwiftUI

/// One sentence with a tinted symbol beside it, at footnote size: an aside on a
/// Community form, which works without reading it.
struct CommunityFootnoteLabel: View {
    let text: Text
    let systemImage: String
    let tint: AnyShapeStyle
    /// Set only where a screen names this line. It also merges the symbol into
    /// the sentence, or the identifier would resolve to a container.
    var identifier: String?

    var body: some View {
        if let identifier {
            label
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(identifier)
        } else {
            label
        }
    }

    private var label: some View {
        Label {
            text
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
        }
        .font(.footnote)
    }
}
