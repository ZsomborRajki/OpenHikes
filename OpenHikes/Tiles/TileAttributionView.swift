//
//  TileAttributionView.swift
//  OpenHikes
//
//  Draws a tile source's credits with each credited party linked to its
//  license. One `AttributedString` rather than a row of `Link`s, which at
//  larger text sizes would clip a credit that no provider here allows to be
//  cut.
//

import SwiftUI

struct TileAttributionView: View {
    let attribution: TileAttribution

    @Environment(\.openURL) private var openURL

    var body: some View {
        Text(attributedCredits)
            // The links inherit this; without it they read as plain text.
            .tint(.accentColor)
            .fixedSize(horizontal: false, vertical: true)
            // One element rather than a node per link: a 16pt-tall link is a
            // target Switch Control and Voice Control users cannot hit, and the
            // audit says so. Each license stays reachable as a named action.
            .frame(maxWidth: .infinity, minHeight: AccessibilityMetrics.minimumTapTarget)
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(attribution.plainText)
            .accessibilityActions {
                ForEach(attribution.credits.filter { $0.url != nil }) { credit in
                    Button(credit.title) {
                        if let url = credit.url { openURL(url) }
                    }
                }
            }
            .accessibilityIdentifier("tile-attribution")
    }

    /// The credits as one run of text, with each party's title carrying its
    /// license link.
    private var attributedCredits: AttributedString {
        var result = AttributedString()
        for (index, credit) in attribution.credits.enumerated() {
            if index > 0 {
                result += AttributedString(", ")
            }
            result += AttributedString("\(credit.prefix) ")

            var title = AttributedString(credit.title)
            if let url = credit.url {
                title.link = url
                // Underlined as well as tinted, for anyone who cannot tell the
                // color.
                title.underlineStyle = .single
            }
            result += title
        }
        return result
    }
}

#Preview("Attribution") {
    VStack(spacing: 8) {
        ForEach(TileProvider.all) { provider in
            TileAttributionView(attribution: provider.attribution)
        }
    }
    .font(.caption)
    .foregroundStyle(.secondary)
    .multilineTextAlignment(.center)
    .padding()
}
