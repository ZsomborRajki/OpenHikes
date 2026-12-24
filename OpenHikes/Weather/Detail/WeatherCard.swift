//
//  WeatherCard.swift
//  OpenHikes
//
//  The panel every part of the weather sheet is drawn on, and the pieces the
//  panels share. The panel's fill is the sky's to say (``WeatherSky/panel``).
//

import OpenHikesShared
import SwiftUI

enum WeatherCardMetrics {
    static let spacing: CGFloat = 12
    static let padding: CGFloat = 16
    static let headingSpacing: CGFloat = 10
    static let margin: CGFloat = 16
    static let cornerRadius: CGFloat = 22
    static let rowPadding: CGFloat = 11
    /// As wide as the sheet's column gets, so that an iPad's sheet does not
    /// pull the figures of a row apart.
    static let readableWidth: CGFloat = 560
    static let ruleOpacity = 0.16
    static let ruleThickness: CGFloat = 0.5
    static let barThickness: CGFloat = 5

    static var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }
}

extension ShapeStyle where Self == Color {
    /// The sheet's quieter text. **On a panel only**, never on the bare sky
    /// (``WeatherSky/quietTextOpacity``).
    ///
    /// Not the system's `.secondary`: over this sky, on iOS 27.2, text in it
    /// opened a saturated light blue and turned grey at the first scroll.
    static var weatherDim: Color { .white.opacity(WeatherSky.quietTextOpacity) }

    static var weatherRainChance: Color { Color(hex: WeatherSky.rainChanceTint) ?? .cyan }
}

/// The hairline between two rows of a panel.
struct WeatherRule: View {
    var body: some View {
        Rectangle()
            .fill(.white.opacity(WeatherCardMetrics.ruleOpacity))
            .frame(height: WeatherCardMetrics.ruleThickness)
            .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// The sky the weather sheet is drawn on, for its panels' fill.
    @Entry var weatherSky = WeatherSky.unknown
}

extension View {
    /// Draws the sheet's panel behind this view, and keeps what scrolls inside
    /// it within its corners.
    func weatherCardSurface() -> some View {
        modifier(WeatherCardSurface())
    }
}

private struct WeatherCardSurface: ViewModifier {
    @Environment(\.weatherSky) private var sky

    func body(content: Content) -> some View {
        let panel = sky.panel
        content
            .background(
                (Color(hex: panel.tint) ?? .black).opacity(panel.opacity),
                in: WeatherCardMetrics.shape
            )
            .clipShape(WeatherCardMetrics.shape)
    }
}

struct WeatherCard<Content: View>: View {
    private let title: LocalizedStringKey
    private let systemImage: String
    private let bleeds: Bool
    private let content: Content

    /// - Parameter bleeds: whether the contents run to the panel's edges, as a
    ///   strip that scrolls sideways does.
    init(
        _ title: LocalizedStringKey,
        systemImage: String,
        bleeds: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.bleeds = bleeds
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: WeatherCardMetrics.headingSpacing) {
            WeatherCardHeading(title: title, systemImage: systemImage)
                .padding(.horizontal, WeatherCardMetrics.padding)
            content
                .padding(.horizontal, bleeds ? 0 : WeatherCardMetrics.padding)
        }
        .padding(.top, WeatherCardMetrics.padding)
        .padding(.bottom, WeatherCardMetrics.headingSpacing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .weatherCardSurface()
    }
}

struct WeatherCardHeading: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.weatherDim)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A label and its value on one line, as one accessibility element.
struct WeatherCardRow: View {
    private static let spacing: CGFloat = 12

    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
            Text(label)
            Spacer(minLength: 0)
            Text(value)
                .foregroundStyle(.weatherDim)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(.vertical, WeatherCardMetrics.rowPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

struct WeatherRowItem: Identifiable {
    /// What a test finds the row by.
    let id: String
    let label: LocalizedStringKey
    let value: String
}

struct WeatherRows: View {
    let rows: [WeatherRowItem]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                if row.id != rows.first?.id {
                    WeatherRule()
                }
                WeatherCardRow(label: row.label, value: row.value)
                    .accessibilityIdentifier(row.id)
            }
        }
    }
}

/// A panel's text beside its drawing, or above it at an accessibility text
/// size, where the text needs the whole width.
struct WeatherBeside<Leading: View, Trailing: View>: View {
    private let leading: Leading
    private let trailing: Trailing

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: WeatherCardMetrics.spacing) {
                leading
                trailing
            }
        } else {
            HStack(alignment: .center, spacing: WeatherCardMetrics.padding) {
                leading
                trailing
            }
        }
    }
}

/// Marks a value on a colored bar.
struct WeatherBarMarker: View {
    private static let ring: CGFloat = 2
    private static let ringOpacity = 0.45
    static let diameter = WeatherCardMetrics.barThickness + ring

    var body: some View {
        Circle()
            .fill(.white)
            .stroke(.black.opacity(Self.ringOpacity), lineWidth: Self.ring)
            .frame(width: Self.diameter, height: Self.diameter)
    }
}

/// A sky's glyph, with the chance of rain under it. The chance's line is kept
/// when nothing is drawn on it, so that the glyphs stay level.
struct WeatherGlyph: View {
    let symbolName: String
    let precipitationChance: Double

    var body: some View {
        VStack(spacing: 1) {
            Image(systemName: symbolName)
                .symbolRenderingMode(.multicolor)
                .font(.title3)
                .accessibilityHidden(true)
            Text(verbatim: WeatherReadingFormat.precipitationChance(precipitationChance) ?? " ")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.weatherRainChance)
                .lineLimit(1)
                .fixedSize()
        }
    }
}
