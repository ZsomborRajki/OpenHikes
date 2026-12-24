//
//  HikeStatsViews.swift
//  OpenHikes
//
//  The figures every screen about one walk draws, and the hike detail's
//  metadata rows.
//
//  Every caption reaches the String Catalog. ``Stat`` takes its words as a
//  `LocalizedStringResource` and resolves them, because it is built off the
//  main actor. A view takes a `LocalizedStringKey`. Never a bare `String`,
//  which is drawn as it is and extracted nowhere.
//

import Algorithms
import SwiftUI

nonisolated struct Stat: Identifiable, Sendable {
    let id = UUID()
    let label: String
    let value: String
    /// Where VoiceOver should not read ``label``: "Average Speed" for "Avg
    /// Speed".
    let spokenLabel: String?
    /// Where VoiceOver should not read ``value``: "5.2 kilometers" for "5.2 km".
    let spokenValue: String?

    init(
        _ label: LocalizedStringResource,
        _ value: String,
        spokenAs spokenLabel: LocalizedStringResource? = nil,
        spokenValue: String? = nil
    ) {
        self.label = String(localized: label)
        self.value = value
        self.spokenLabel = spokenLabel.map { String(localized: $0) }
        self.spokenValue = spokenValue
    }
}

nonisolated enum StatCardMetrics {
    static let sectionSpacing: CGFloat = 20
    static let stripSpacing: CGFloat = 12
    static let listCornerRadius: CGFloat = 12
    static let listPadding: CGFloat = 16
    static let rowMinimumHeight: CGFloat = 44
    static let minimumScale: CGFloat = 0.7
}

/// The headline figures, side by side with a hairline between each. A column
/// at an accessibility text size, where three would each have to shrink to
/// fit.
struct StatStrip<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ViewBuilder let content: Content

    var body: some View {
        layout {
            // Asked of the resolved subviews, so a figure left out behind an
            // `if` leaves no hairline.
            Group(subviews: content) { figures in
                ForEach(figures) { figure in
                    if figure.id != figures.first?.id {
                        Divider()
                    }
                    figure
                }
            }
        }
        // Or a vertical divider stretches to the height of the screen.
        .fixedSize(horizontal: false, vertical: true)
    }

    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: StatCardMetrics.stripSpacing))
            : AnyLayout(HStackLayout(alignment: .top, spacing: StatCardMetrics.stripSpacing))
    }
}

/// A caption written at the call site, as a key the String Catalog lists, or
/// words already resolved, which must not be looked up a second time.
/// Comparable, unlike the `Text` it draws, for ``StatFigure``'s `==`.
enum StatCaption: Equatable {
    case key(LocalizedStringKey)
    case verbatim(String)

    var text: Text {
        switch self {
        case .key(let key): Text(key)
        case .verbatim(let words): Text(verbatim: words)
        }
    }
}

/// One figure in a ``StatStrip``, a caption over the number. It stores the
/// formatted value: holding only a reference, the recording screen's clock
/// would be the same view on every tick, and freeze.
struct StatFigure: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let label: StatCaption
    let value: String
    /// See ``Stat/spokenLabel``.
    var spokenLabel: StatCaption?
    /// See ``Stat/spokenValue``.
    var spokenValue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            label.text
                .textCase(.uppercase)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(StatCardMetrics.minimumScale)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.primary)
                // In a column the value may wrap and grow.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(
                    dynamicTypeSize.isAccessibilitySize ? 1 : StatCardMetrics.minimumScale
                )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // One fact, one stop. The caption is spoken from `label`, because
        // VoiceOver would spell out the uppercased text.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((spokenLabel ?? label).text)
        .accessibilityValue(spokenValue ?? value)
    }
}

/// Compared by what it draws and says, written out because the environment reader is
/// not a value. Without it every pass of the hike detail runs every figure
/// again.
extension StatFigure: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.label == rhs.label && lhs.value == rhs.value && lhs.spokenLabel == rhs.spokenLabel
            && lhs.spokenValue == rhs.spokenValue
    }
}

extension StatFigure {
    init(
        label: LocalizedStringKey,
        value: String,
        spokenLabel: LocalizedStringKey? = nil,
        spokenValue: String? = nil
    ) {
        self.init(
            label: .key(label),
            value: value,
            spokenLabel: spokenLabel.map(StatCaption.key),
            spokenValue: spokenValue
        )
    }

    /// Whole, so that what it is spoken by comes with it.
    init(_ stat: Stat) {
        self.init(
            label: .verbatim(stat.label),
            value: stat.value,
            spokenLabel: stat.spokenLabel.map(StatCaption.verbatim),
            spokenValue: stat.spokenValue
        )
    }
}

/// A ``PlaceCardList`` that always has a heading.
struct StatList<Content: View>: View {
    /// `String(localized:)`, as every ``PlaceCardList`` title is.
    var title = String(localized: "Statistics")
    @ViewBuilder let content: Content

    var body: some View {
        PlaceCardList(title: title) { content }
    }
}

/// Figures under a heading, two to a row in one card, which leaves a caption
/// room for *Overall Avg Speed*. One to a row at an accessibility text size.
struct StatGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let rowSpacing: CGFloat = 14

    /// `String(localized:)`, as every ``PlaceCardList`` title is.
    var title = String(localized: "Statistics")
    let stats: [Stat]

    var body: some View {
        if !stats.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Grid(
                    alignment: .topLeading,
                    horizontalSpacing: StatCardMetrics.stripSpacing,
                    verticalSpacing: Self.rowSpacing
                ) {
                    ForEach(stats.chunks(ofCount: columns), id: \.first?.id) { row in
                        GridRow {
                            ForEach(row) { stat in
                                StatFigure(stat)
                            }
                        }
                    }
                }
                .padding(.vertical, StatCardMetrics.listPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .placeCardGroup()
            }
        }
    }

    private var columns: Int { dynamicTypeSize.isAccessibilitySize ? 1 : 2 }
}

/// One row of a ``StatList``. At an accessibility text size the value goes
/// under the label.
struct StatRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let label: StatCaption
    let value: String
    /// See ``Stat/spokenLabel``.
    var spokenLabel: StatCaption?
    /// See ``Stat/spokenValue``.
    var spokenValue: String?

    var body: some View {
        layout {
            label.text
                .foregroundStyle(.primary)
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .frame(
                    maxWidth: .infinity,
                    alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing
                )
        }
        .font(.body)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: StatCardMetrics.rowMinimumHeight, alignment: .leading)
        // Without a shape the element is framed by its text alone, which the
        // accessibility audit reports as too small to touch.
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((spokenLabel ?? label).text)
        .accessibilityValue(spokenValue ?? value)
    }

    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    }
}

/// See ``StatFigure``'s `==`.
extension StatRow: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.label == rhs.label && lhs.value == rhs.value && lhs.spokenLabel == rhs.spokenLabel
            && lhs.spokenValue == rhs.spokenValue
    }
}

extension StatRow {
    init(
        label: LocalizedStringKey,
        value: String,
        spokenLabel: LocalizedStringKey? = nil,
        spokenValue: String? = nil
    ) {
        self.init(
            label: .key(label),
            value: value,
            spokenLabel: spokenLabel.map(StatCaption.key),
            spokenValue: spokenValue
        )
    }

    /// For words another type has already resolved.
    init(verbatim label: String, value: String, spokenValue: String? = nil) {
        self.init(label: .verbatim(label), value: value, spokenValue: spokenValue)
    }

    init(_ stat: Stat) {
        self.init(
            label: .verbatim(stat.label),
            value: stat.value,
            spokenLabel: stat.spokenLabel.map(StatCaption.verbatim),
            spokenValue: stat.spokenValue
        )
    }
}

struct DetailRow: View {
    /// One width for every icon, so the labels beside them line up.
    private static let iconWidth: CGFloat = 26
    private static let iconSpacing: CGFloat = 10

    let label: LocalizedStringKey
    let value: String
    /// Only where a symbol says what the label says.
    var systemImage: String?

    var body: some View {
        HStack(spacing: Self.iconSpacing) {
            if let systemImage {
                // VoiceOver skips it, because the label is spoken.
                Image(systemName: systemImage)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: Self.iconWidth)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}
