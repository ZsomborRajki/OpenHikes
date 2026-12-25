//
//  WalkShareCanvas.swift
//  OpenHikes
//
//  The share card itself: the picture filling it, the boxes over it, and the
//  OpenHikes wordmark along the bottom.
//
//  One canvas draws both the editor and the exported picture, which is the
//  same layout at a larger pixel scale, so every length is a multiple of
//  ``WalkShareMetrics/unit(for:)``. Nothing here is a material or Liquid
//  Glass: `ImageRenderer` draws neither. The frost under a box is the
//  picture's own blurred copy, cut to the box: see ``WalkShareFrostLayer``.
//

import SwiftUI
import UIKit

/// What a card says, fixed for as long as it is open. A value the export can
/// carry off the main actor.
nonisolated struct WalkShareCard: Sendable {
    let figures: WalkShareFigures
    let shape: WalkShareRouteShape
    var elevation = WalkShareElevationShape.empty
    /// What a map is drawn from.
    var track = WalkShareTrack.empty
    /// For ``WalkShareLineColor/trail`` and for a card with no picture.
    let tint: Color
    /// The one the app wore as the card was made, which signs it.
    let icon: AppIconChoice
}

/// The card's one length: everything on it is a multiple of this.
nonisolated enum WalkShareMetrics {
    /// The width the boxes' natural sizes were designed at.
    static let referenceWidth: CGFloat = 402

    static func unit(for canvas: CGSize) -> CGFloat {
        canvas.width / referenceWidth
    }

    /// The signature's length: ``unit(for:)``, held to its share of the band
    /// along the bottom. The unit grows with the card's width and the band with
    /// its height, so on a wide card the icon would outgrow it.
    static func signatureUnit(for canvas: CGSize) -> CGFloat {
        let room = canvas.height * WalkShareLayout.wordmarkBand * signatureShare
        return min(unit(for: canvas), room / WalkShareWordmark.height)
    }

    /// How much of the band's height the signature may take.
    static let signatureShare: CGFloat = 0.7

    /// How dark the tint over a box's frost is where the picture is dark
    /// enough.
    static let backingOpacity: CGFloat = 0.26

    /// The brightest the picture may be under the white figures, as the gray of
    /// the same luminance. Over it the smallest of them stand at 4.5:1, which
    /// is what WCAG asks of small text. The scrim and the frost's tint both
    /// darken the picture to it, on the encoded values, as the canvas
    /// composites.
    static let legibleGround: CGFloat = 0.38

    /// How dark the tint under white text is, over ground as bright as
    /// `brightness`: as much darker than ``backingOpacity`` as
    /// ``legibleGround`` takes.
    static func backingOpacity(over brightness: CGFloat) -> CGFloat {
        guard brightness.isFinite, brightness > legibleGround else { return backingOpacity }
        return min(1, max(backingOpacity, 1 - legibleGround / brightness))
    }
    /// Slight: the scrim carries the figures, and this only keeps a letter's
    /// edge on a bright patch.
    static let shadowOpacity: CGFloat = 0.35
}

/// Where the figures are when they are drawn straight onto the picture, for
/// ``WalkShareScrim``.
struct WalkShareScrimKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

struct WalkShareCanvas<Picture: View, Frost: View, Box: View>: View {
    let size: CGSize
    let icon: AppIconChoice
    @ViewBuilder let picture: () -> Picture
    /// What shows through each box's card backing, handed where each is.
    @ViewBuilder let frost: ([WalkShareFrostPlacement]) -> Frost
    @ViewBuilder let box: (WalkShareWidget) -> Box

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(WalkShareWidget.drawOrder, id: \.self) { widget in
                box(widget)
            }
            WalkShareWordmark(icon: icon, unit: WalkShareMetrics.signatureUnit(for: size))
                .position(x: size.width / 2, y: size.height * (1 - WalkShareLayout.wordmarkBand / 2))
        }
        .frame(width: size.width, height: size.height)
        // Back to front: the picture, the scrim, the frost, then the boxes.
        .backgroundPreferenceValue(WalkShareFrostKey.self) { patches in
            GeometryReader { proxy in
                frost(patches.map { patch in
                    WalkShareFrostPlacement(
                        frame: proxy[patch.bounds],
                        cornerRadius: patch.cornerRadius,
                        isText: patch.isText
                    )
                })
                .allowsHitTesting(false)
            }
        }
        .backgroundPreferenceValue(WalkShareScrimKey.self) { anchor in
            GeometryReader { proxy in
                WalkShareScrimLayer(
                    scrim: anchor.map { WalkShareScrim(under: proxy[$0], on: size) },
                    size: size
                )
            }
        }
        .background { picture() }
        .clipped()
    }
}

struct WalkSharePhotoLayer: View {
    let photo: UIImage
    let frame: WalkSharePhotoFrame
    let size: CGSize
    /// The size the framing is worked out for, when `photo` is a smaller copy
    /// that has to be drawn exactly over the picture.
    var imageSize: CGSize?

    var body: some View {
        let drawn = frame.drawnSize(of: imageSize ?? photo.size, on: size)
        Image(uiImage: photo)
            .resizable()
            .interpolation(.high)
            .frame(width: drawn.width, height: drawn.height)
            .position(
                x: size.width / 2 + frame.offset.dx * size.width,
                y: size.height / 2 + frame.offset.dy * size.height
            )
            .frame(width: size.width, height: size.height)
            .clipped()
            .accessibilityHidden(true)
    }
}

/// What a card with no picture yet is drawn on: the hike's own color,
/// darkening downwards, so white figures can be read on any tint.
struct WalkSharePlainLayer: View {
    let tint: Color

    /// How far towards black the color is at each end. A map's poster uses the
    /// same, because it takes this layer's place.
    nonisolated static let topShade = 0.3
    nonisolated static let bottomShade = 0.72

    var body: some View {
        LinearGradient(
            colors: [
                tint.mix(with: .black, by: Self.topShade),
                tint.mix(with: .black, by: Self.bottomShade),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .accessibilityHidden(true)
    }
}

/// A card's picture standing still, or its plain ground when it has none.
struct WalkSharePictureLayer: View {
    let picture: WalkSharePicture?
    var blurred = false
    let frame: WalkSharePhotoFrame
    let tint: Color
    let size: CGSize

    var body: some View {
        if let picture {
            WalkSharePhotoLayer(
                photo: blurred ? picture.blurred : picture.image,
                frame: frame,
                size: size,
                imageSize: picture.image.size
            )
        } else {
            WalkSharePlainLayer(tint: tint)
                .frame(width: size.width, height: size.height)
        }
    }
}

struct WalkShareBoxContent: View {
    let widget: WalkShareWidget
    let card: WalkShareCard
    let layout: WalkShareLayout
    /// ``WalkShareMetrics/unit(for:)`` times the box's own scale.
    let metric: CGFloat
    /// Bounds how wide the figures may grow.
    let canvas: CGSize

    var body: some View {
        let color = layout.lineColor.color(tint: card.tint)
        switch widget {
        case .stats:
            WalkShareStatsBox(
                figures: card.figures,
                shown: layout.shownStats,
                showsDate: layout.showsDate,
                style: layout.statsStyle,
                metric: metric,
                widthLimit: WalkShareLayout.safeFrame(on: canvas).width
            )
        case .route:
            WalkShareRouteBox(
                shape: card.shape,
                style: layout.routeStyle,
                color: color,
                casing: layout.lineColor.casing,
                metric: metric
            )
        case .elevation:
            WalkShareElevationBox(
                shape: card.elevation,
                style: layout.elevationStyle,
                color: color,
                casing: layout.lineColor.casing,
                metric: metric
            )
        }
    }
}

extension WalkShareLineColor {
    /// Not quite black, which on a photograph reads as a hole in it.
    private static let blackWhite: CGFloat = 0.08
    static let darkCasingOpacity: CGFloat = 0.45
    private static let lightCasingOpacity: CGFloat = 0.6

    func color(tint: Color) -> Color {
        switch self {
        case .white: .white
        case .trail: tint
        case .black: Color(white: Self.blackWhite)
        }
    }

    /// The thin edge that keeps the line apart from the picture.
    var casing: Color {
        switch self {
        case .white, .trail: .black.opacity(Self.darkCasingOpacity)
        case .black: .white.opacity(Self.lightCasingOpacity)
        }
    }
}

/// The export's box, which nothing moves.
struct WalkSharePlacedBox: View {
    let widget: WalkShareWidget
    let card: WalkShareCard
    let layout: WalkShareLayout
    let size: CGSize

    var body: some View {
        let placement = layout[widget]
        WalkShareBoxPosition(center: CGPoint(x: placement.center.x * size.width, y: placement.center.y * size.height)) {
            WalkShareBoxContent(
                widget: widget,
                card: card,
                layout: layout,
                metric: WalkShareMetrics.unit(for: size) * placement.scale,
                canvas: size
            )
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Its one box centered on `center`, or as near it as the box can sit inside
/// the card's margins and clear of the wordmark.
///
/// The clamp is part of the layout, because a stored center may not fit the
/// box now drawn, and `ImageRenderer` draws one pass with no measuring first.
private struct WalkShareBoxPosition: Layout {
    let center: CGPoint

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let box = subviews.first else { return }
        let boxSize = box.sizeThatFits(.unspecified)
        let clamped = WalkShareLayout.clampedCenter(center, boxSize: boxSize, canvas: bounds.size)
        box.place(
            at: CGPoint(x: bounds.minX + clamped.x, y: bounds.minY + clamped.y),
            anchor: .center,
            proposal: ProposedViewSize(boxSize)
        )
    }
}

/// The fixed signature along the card's bottom edge: the icon the hiker has
/// chosen for the app, cut to an icon's corners, and the app's name.
struct WalkShareWordmark: View {
    let icon: AppIconChoice
    /// ``WalkShareMetrics/signatureUnit(for:)``.
    let unit: CGFloat

    /// How tall the signature stands, in units.
    nonisolated static let height: CGFloat = iconSize

    private static let opacity: CGFloat = 0.92
    nonisolated private static let iconSize: CGFloat = 26
    private static let iconCornerRadius: CGFloat = 6
    /// The icon's ground is near black: without a hairline it has no edge on a
    /// dark photograph.
    private static let iconEdgeOpacity: CGFloat = 0.3

    var body: some View {
        let corner = RoundedRectangle(cornerRadius: Self.iconCornerRadius * unit, style: .continuous)
        HStack(spacing: 8 * unit) {
            Image(icon.preview)
                .resizable()
                .interpolation(.high)
                .frame(width: Self.iconSize * unit, height: Self.iconSize * unit)
                .clipShape(corner)
                .overlay(corner.strokeBorder(.white.opacity(Self.iconEdgeOpacity), lineWidth: 0.5 * unit))
            Text("OpenHikes")
                .font(.system(size: 15 * unit, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(Self.opacity))
        }
        .shadow(color: .black.opacity(0.5), radius: 3 * unit, y: 1 * unit)
        .fixedSize()
        .accessibilityHidden(true)
    }
}
