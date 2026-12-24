//
//  WatchFigure.swift
//  OpenHikesWatch
//
//  One labeled number, as one accessibility element.
//

import OpenHikesShared
import SwiftUI

struct WatchFigure: View {
    /// How far a value may shrink: 0.6 is where the digits stop being legible
    /// at arm's length.
    private static let minimumScale = 0.6
    /// In points at the default text size. Scaled with `.caption2`, and free to
    /// wrap at the largest sizes.
    @ScaledMetric(relativeTo: .caption2) private var captionSize = 10.0

    let title: Text
    let value: String
    /// What VoiceOver reads the figure by, where ``title`` is shortened to fit
    /// the tile. `nil` reads ``title``.
    var spokenTitle: Text?
    /// ``value`` with its unit in words. `nil` for a figure with no unit to say.
    var spokenValue: String?

    /// The caption is a key, so that a literal at the call site is extracted
    /// into the String Catalog, as a `String` would not be.
    init(
        title: LocalizedStringKey,
        value: String,
        spokenTitle: LocalizedStringKey? = nil,
        spokenValue: String? = nil
    ) {
        self.title = Text(title)
        self.value = value
        self.spokenTitle = spokenTitle.map { Text($0) }
        self.spokenValue = spokenValue
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(value)
                .font(.headline.monospacedDigit())
                .minimumScaleFactor(Self.minimumScale)
                .lineLimit(1)
            title
                .font(.system(size: captionSize))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenTitle ?? title)
        .accessibilityValue(spokenValue ?? value)
    }
}

extension WatchFigure {
    /// A figure whose caption and value were decided together.
    init(_ figure: WatchRecordingFigures.Figure) {
        self.init(
            title: figure.caption.label,
            value: figure.value,
            spokenTitle: figure.caption.spokenLabel,
            spokenValue: figure.spokenValue
        )
    }

    /// A figure whose caption was looked up under a key of its own (*One
    /// English word that a translation splits takes a second key* in
    /// `AGENTS.md`).
    init(caption: String, value: String) {
        title = Text(verbatim: caption)
        self.value = value
    }
}
