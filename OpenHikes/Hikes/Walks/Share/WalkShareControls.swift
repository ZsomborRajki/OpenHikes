//
//  WalkShareControls.swift
//  OpenHikes
//
//  The share card editor's controls: the card's shape and what is on it, in
//  the bar, and what the selected box can change, on a small bar beside it.
//
//  There is no settings screen. What a box can change appears beside that
//  box when it is tapped, and goes when the picture is. Each choice is shown
//  as what it gives, a swatch of the line's colour or of the box with and
//  without its backing, because the words they replaced ("Card", "Trail")
//  named the option and left the hiker to try it to find out.
//

import OpenHikesShared
import SwiftUI

// MARK: - In the bar

/// The card's shape, as three ratios.
struct WalkShareFormatPicker: View {
    let model: WalkShareEditorModel

    private static let chipHeight: CGFloat = 30
    private static let trackHeight: CGFloat = 36
    private static let trackOpacity: CGFloat = 0.16

    var body: some View {
        let chosen = model.layout.format
        HStack(spacing: 0) {
            ForEach(WalkShareFormat.pickerOrder, id: \.self) { format in
                Button {
                    model.setFormat(format)
                } label: {
                    Text(verbatim: format.ratio)
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(format == chosen ? .black : .white)
                        .padding(.horizontal, 11)
                        .frame(height: Self.chipHeight)
                        .background(format == chosen ? .white : .clear, in: .capsule)
                        .minimumTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(format.name))
                .accessibilityAddTraits(format == chosen ? .isSelected : [])
                .accessibilityIdentifier("walk-share-format-\(format.rawValue)")
            }
        }
        .background {
            Capsule()
                .fill(.white.opacity(Self.trackOpacity))
                .frame(height: Self.trackHeight)
        }
        .sensoryFeedback(HapticMoment.choiceChanged.feedback, trigger: chosen)
        // A map is drawn to the card's shape, so a card on one draws it
        // again here — see ``WalkShareEditorModel/redrawMapIfShown()``.
        .task(id: chosen) { await model.redrawMapIfShown() }
    }
}

/// Which boxes are on the card, and the way back to where they began.
struct WalkShareLayoutMenu: View {
    let model: WalkShareEditorModel

    var body: some View {
        Menu {
            Section {
                ForEach(WalkShareWidget.menuOrder, id: \.self) { widget in
                    Toggle(
                        widget.name,
                        systemImage: widget.symbol,
                        isOn: Binding(
                            get: { model.isShown(widget) },
                            set: { model.setHidden(!$0, widget) }
                        )
                    )
                    // A box with nothing to draw here: a trail with no
                    // heights has no profile, and a map draws the route.
                    .disabled(!model.isAvailable(widget))
                }
            }
            Button("Reset Layout", systemImage: "arrow.counterclockwise") {
                model.resetLayout()
            }
            .accessibilityIdentifier("walk-share-reset")
        } label: {
            Label("Layout", systemImage: "square.on.square.dashed")
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityIdentifier("walk-share-layout")
    }
}

extension WalkShareWidget {
    /// What the box is called, in the layout menu and to VoiceOver.
    var name: String {
        switch self {
        case .stats: String(localized: "Figures")
        case .route: String(localized: "Route")
        case .elevation: String(localized: "Elevation")
        }
    }

    var symbol: String {
        switch self {
        case .stats: "textformat.123"
        case .route: "point.topleft.down.to.point.bottomright.curvepath"
        case .elevation: "mountain.2"
        }
    }

    /// The box in little, for the swatches of its two styles. The figures'
    /// is plain letters: their menu symbol, drawn twice side by side at a
    /// swatch's size, read as a number to be typed.
    var swatchSymbol: String {
        self == .stats ? "textformat" : symbol
    }
}

/// The share item, in a view of its own so a settled layout rebuilds this
/// button and not the editor around it.
struct WalkShareButton: View {
    let model: WalkShareEditorModel

    var body: some View {
        ShareLink(
            item: model.shareImage,
            preview: SharePreview(
                model.card.figures.title,
                icon: Image(systemName: "photo")
            )
        ) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .accessibilityLabel("Share hike card")
        .disabled(model.canvasSize == .zero)
        .accessibilityIdentifier("walk-share-send")
    }
}

// MARK: - Beside the selected box

/// What the selected box can change.
struct WalkShareBoxControls: View {
    let model: WalkShareEditorModel
    let widget: WalkShareWidget

    private static let dividerHeight: CGFloat = 22

    var body: some View {
        HStack(spacing: 4) {
            styleSwatches
            divider
            switch widget {
            case .stats: figuresMenu
            case .route, .elevation: colorSwatches
            }
            divider
            Button {
                model.setHidden(true, widget)
            } label: {
                Image(systemName: "eye.slash")
                    .font(.body.weight(.medium))
                    .minimumTapTarget()
            }
            .accessibilityLabel("Hide")
            .accessibilityIdentifier("walk-share-hide")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .glassSurface(.regular, in: .capsule)
        // A container of its own, so the bar's identifier stays on the bar:
        // on a plain stack SwiftUI pushes it down onto its controls, and the
        // leaf identifiers under it are lost.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("walk-share-controls")
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.25))
            .frame(width: 1, height: Self.dividerHeight)
            .accessibilityHidden(true)
    }

    /// The box straight on the picture, or on its frosted card.
    private var styleSwatches: some View {
        let style = model.layout.style(of: widget)
        return HStack(spacing: 0) {
            ForEach([WalkShareBoxStyle.bare, .card], id: \.self) { option in
                Button {
                    model.setStyle(option, of: widget)
                } label: {
                    WalkShareStyleSwatch(
                        symbol: widget.swatchSymbol,
                        isCard: option == .card,
                        isChosen: option == style
                    )
                    .minimumTapTarget()
                }
                .accessibilityLabel(styleName(option))
                .accessibilityAddTraits(option == style ? .isSelected : [])
                .accessibilityIdentifier("walk-share-style-\(option.rawValue)")
            }
        }
        .sensoryFeedback(HapticMoment.choiceChanged.feedback, trigger: style)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Style")
        .accessibilityIdentifier("walk-share-style")
    }

    private func styleName(_ style: WalkShareBoxStyle) -> String {
        switch (style, widget) {
        case (.card, _): String(localized: "Card")
        case (.bare, .stats): String(localized: "Text")
        case (.bare, .route), (.bare, .elevation): String(localized: "Line")
        }
    }

    /// The colour of the route's line and the profile's, which share one.
    private var colorSwatches: some View {
        let chosen = model.layout.lineColor
        return HStack(spacing: 0) {
            ForEach(WalkShareLineColor.pickerOrder, id: \.self) { option in
                Button {
                    model.setLineColor(option)
                } label: {
                    WalkShareColorSwatch(color: option.color(tint: model.card.tint), isChosen: option == chosen)
                        .minimumTapTarget()
                }
                .accessibilityLabel(Text(option.label))
                .accessibilityAddTraits(option == chosen ? .isSelected : [])
                .accessibilityIdentifier("walk-share-line-color-\(option.rawValue)")
            }
        }
        .sensoryFeedback(HapticMoment.choiceChanged.feedback, trigger: chosen)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Line Color")
        .accessibilityIdentifier("walk-share-line-color")
    }

    /// Which figures the box prints. At the limit the ones not shown are
    /// disabled, and the last one shown cannot be switched off, which is the
    /// rule ``WalkShareLayout/toggling(_:)`` keeps whatever the menu does.
    /// The date is apart from them: it is printed under the name, and costs
    /// none of the figures' places.
    private var figuresMenu: some View {
        let shown = model.layout.shownStats
        return Menu {
            Section {
                ForEach(WalkShareStat.menuOrder, id: \.self) { stat in
                    let isOn = shown.contains(stat)
                    Toggle(
                        stat.name,
                        systemImage: stat.symbol,
                        isOn: Binding(get: { isOn }, set: { _ in model.toggle(stat) })
                    )
                    .disabled(isOn ? shown.count == 1 : shown.count >= WalkShareStat.maximumShown)
                }
            }
            Toggle(
                "Date",
                systemImage: "calendar",
                isOn: Binding(get: { model.layout.showsDate }, set: { model.setShowsDate($0) })
            )
        } label: {
            Label("Figures", systemImage: "list.bullet")
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 8)
                .minimumTapTarget()
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityIdentifier("walk-share-figures")
    }
}

/// A box's style as a picture of it: its glyph alone, or on a card.
private struct WalkShareStyleSwatch: View {
    let symbol: String
    let isCard: Bool
    let isChosen: Bool

    private static let side: CGFloat = 30
    private static let cornerRadius: CGFloat = 8
    private static let cardOpacity: CGFloat = 0.3

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius)
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .frame(width: Self.side, height: Self.side)
            .background(.white.opacity(isCard ? Self.cardOpacity : 0), in: shape)
            .overlay {
                shape.strokeBorder(.white.opacity(isChosen ? 1 : 0), lineWidth: 2)
                    .padding(-3)
            }
            .accessibilityHidden(true)
    }
}

/// A line colour as a dot of it, ringed when it is the one chosen.
private struct WalkShareColorSwatch: View {
    let color: Color
    let isChosen: Bool

    private static let side: CGFloat = 22
    /// The edge that keeps a dark dot apart from the bar.
    private static let edgeOpacity: CGFloat = 0.45

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: Self.side, height: Self.side)
            .overlay { Circle().strokeBorder(.white.opacity(Self.edgeOpacity), lineWidth: 1) }
            .overlay {
                Circle()
                    .strokeBorder(.white.opacity(isChosen ? 1 : 0), lineWidth: 2)
                    .padding(-4)
            }
            .accessibilityHidden(true)
    }
}
