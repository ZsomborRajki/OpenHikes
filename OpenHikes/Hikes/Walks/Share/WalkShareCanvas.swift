//
//  WalkShareCanvas.swift
//  OpenHikes
//
//  The share card itself: the picture filling it, the boxes over it, and the
//  OpenHikes wordmark fixed along the bottom.
//
//  One canvas draws both the editor and the exported picture, so what is sent
//  is what was arranged. The editor hands it boxes and a picture that take
//  gestures; the export hands it the same boxes standing still, and renders
//  the whole thing at the same point size with a larger pixel scale — which is
//  why every length here is a multiple of ``WalkShareMetrics/unit(for:)``
//  rather than a fixed number of points.
//
//  Nothing here is drawn with a material or Liquid Glass. `ImageRenderer`
//  draws neither, so a backing that looked frosted in the editor would arrive
//  as nothing in the picture. A box's card backing is frosted all the same:
//  the picture's own blurred copy (``WalkSharePicture/blurred``) drawn over
//  the whole card and cut to the boxes that ask for it, which is an ordinary
//  image and looks the same in both — see ``WalkShareFrostLayer``. The boxes say where they are through an
//  anchor, which the renderer resolves in its one pass as the editor does on
//  every frame of a drag.
//

import SwiftUI

/// What a card says, fixed for as long as it is open: the figures and the
/// drawings of the trail. The picture under them is the editor's to change
/// (``WalkShareEditorModel/picture``).
///
/// A value the export can carry off the main actor.
nonisolated struct WalkShareCard: Sendable {
    let figures: WalkShareFigures
    let shape: WalkShareRouteShape
    /// The trail's heights, or ``WalkShareElevationShape/empty`` for a trail
    /// without any.
    var elevation = WalkShareElevationShape.empty
    /// The trail as coordinates, which a map is drawn from.
    var track = WalkShareTrack.empty
    /// The hike's tint, for ``WalkShareLineColor/trail`` and for a card with
    /// no picture.
    let tint: Color
}

/// The card's one length: everything on it is a multiple of this, so the
/// same layout draws the same at any width.
nonisolated enum WalkShareMetrics {
    /// The width the boxes' natural sizes were designed at — an iPhone 18
    /// Pro's, in points.
    static let referenceWidth: CGFloat = 402

    static func unit(for canvas: CGSize) -> CGFloat {
        canvas.width / referenceWidth
    }

    /// The signature's length: ``unit(for:)``, unless that would stand it
    /// taller than ``signatureShare`` of the band along the bottom kept for
    /// it (``WalkShareLayout/wordmarkBand``).
    ///
    /// The unit grows with the card's width and the band with its height,
    /// so on a card wider than it is tall, a phone or an iPad on its side,
    /// the icon outgrew the band and the card's bottom edge cut it off, in
    /// the editor and in the picture sent.
    static func signatureUnit(for canvas: CGSize) -> CGFloat {
        let room = canvas.height * WalkShareLayout.wordmarkBand * signatureShare
        return min(unit(for: canvas), room / WalkShareWordmark.height)
    }

    /// How much of the band's height the signature may take, the rest left
    /// above and below it: an upright card's signature takes under half.
    static let signatureShare: CGFloat = 0.7

    /// How dark the tint over a box's frosted backing is where the picture
    /// under it is dark enough for that, as most are.
    static let backingOpacity: CGFloat = 0.26

    /// The brightest the picture may be under the white figures, as the grey
    /// of the same luminance, 0 for black to 1 for white. Over it the
    /// smallest of them, the figures' names at ``WalkShareStatsBox``'s label
    /// opacity, stand at 4.5:1, which is what WCAG asks of small text. The
    /// scrim under bare figures and the tint over the figures' frost both
    /// darken the picture to it, compositing as the canvas does, on the
    /// encoded values.
    static let legibleGround: CGFloat = 0.38

    /// How dark the tint over a card backing of white text is, over ground
    /// as bright as `brightness` (``WalkShareGround``): ``backingOpacity``
    /// where that keeps it at ``legibleGround``, and as much darker as it
    /// takes where the picture is brighter.
    static func backingOpacity(over brightness: CGFloat) -> CGFloat {
        guard brightness.isFinite, brightness > legibleGround else { return backingOpacity }
        return min(1, max(backingOpacity, 1 - legibleGround / brightness))
    }
    /// How dark the shadow under text drawn straight onto the picture is.
    /// Slight: the scrim under the figures carries them, and this only keeps
    /// a letter's edge on a bright patch.
    static let shadowOpacity: CGFloat = 0.35
}

/// Where the figures are when they are drawn straight onto the picture, for
/// the scrim under them — see ``WalkShareScrim``.
struct WalkShareScrimKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

struct WalkShareCanvas<Picture: View, Frost: View, Box: View>: View {
    let size: CGSize
    @ViewBuilder let picture: () -> Picture
    /// What shows through each box's card backing, handed where each is:
    /// the picture's blurred copy under a tint (``WalkShareFrostLayer``).
    @ViewBuilder let frost: ([WalkShareFrostPlacement]) -> Frost
    @ViewBuilder let box: (WalkShareWidget) -> Box

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(WalkShareWidget.drawOrder, id: \.self) { widget in
                box(widget)
            }
            WalkShareWordmark(unit: WalkShareMetrics.signatureUnit(for: size))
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

/// The picture, framed by `frame`.
struct WalkSharePhotoLayer: View {
    let photo: PhotoImage
    let frame: WalkSharePhotoFrame
    let size: CGSize
    /// The size the framing is worked out for, when `photo` is a smaller
    /// copy of the picture that has to be drawn exactly over it.
    var imageSize: CGSize?

    var body: some View {
        let drawn = frame.drawnSize(of: imageSize ?? photo.size, on: size)
        Image(photoImage: photo)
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

/// What a card with no picture yet is drawn on: the hike's own colour,
/// darkening downwards, so the white figures can be read on any tint.
struct WalkSharePlainLayer: View {
    let tint: Color

    /// How far towards black the colour is at each end, on a map's poster as
    /// here: the poster takes this layer's place once it is drawn.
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

/// A card's picture standing still, or its plain ground when it has none:
/// what the export draws, and the editor while nothing is moving it.
struct WalkSharePictureLayer: View {
    let picture: WalkSharePicture?
    /// Draws the blurred copy rather than the picture.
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

/// One box at its natural size times `scale`, unpositioned.
struct WalkShareBoxContent: View {
    let widget: WalkShareWidget
    let card: WalkShareCard
    let layout: WalkShareLayout
    /// ``WalkShareMetrics/unit(for:)`` times the box's own scale.
    let metric: CGFloat
    /// The card's size, which is what bounds how wide the figures may grow.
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
    /// How strong the edge round a light line is, and round the dark one.
    static let darkCasingOpacity: CGFloat = 0.45
    private static let lightCasingOpacity: CGFloat = 0.6

    /// The colour a line of this choice is drawn in on a hike tinted `tint`.
    func color(tint: Color) -> Color {
        switch self {
        case .white: .white
        case .trail: tint
        case .black: Color(white: Self.blackWhite)
        }
    }

    /// The thin edge that keeps the line apart from the picture: dark round
    /// a light line, light round the dark one.
    var casing: Color {
        switch self {
        case .white, .trail: .black.opacity(Self.darkCasingOpacity)
        case .black: .white.opacity(Self.lightCasingOpacity)
        }
    }
}

/// A box where the layout put it — the export's box, which nothing moves.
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

/// Its one box centred on `center`, in the card's points, or as near it as
/// the box can sit inside the card's margins and clear of the wordmark — the
/// clamp the editor draws with, at the box's size measured in the same pass.
///
/// A stored centre is only known to fit the box it was stored for, and one
/// held against a margin fits none. The box that is exported can be bigger —
/// a figure added since, the card backing, the remembered layout on another
/// trail's longer name — and `ImageRenderer` draws one pass, with no
/// measuring first, so the clamp has to be part of the layout rather than a
/// position worked out beforehand.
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

/// The fixed signature along the card's bottom edge: the app's icon, then its
/// name.
///
/// The icon rather than a hiking figure, which is any hiking app's: the
/// picture leaves the app, and the icon is what somebody who sees it would
/// look for. It is an image set of its own (`AppIconMark`), a small copy of
/// the icon, because an app icon set cannot be loaded as an image. Cut to an
/// icon's corners here, since nothing masks it as the Home Screen does.
struct WalkShareWordmark: View {
    /// ``WalkShareMetrics/signatureUnit(for:)``.
    let unit: CGFloat

    /// How tall the signature stands, in units: its icon's side, the
    /// tallest thing in it.
    nonisolated static let height: CGFloat = iconSize

    private static let opacity: CGFloat = 0.92
    /// The icon's side, against the name's 15: its capitals' height twice
    /// over and a little more, as an icon stands beside an app's name in a
    /// list.
    nonisolated private static let iconSize: CGFloat = 26
    /// An icon's corner at that size, a little under a quarter of its side.
    private static let iconCornerRadius: CGFloat = 6
    /// How strong the hairline round the icon is. Its ground is near black,
    /// so without one it has no edge on a dark photograph.
    private static let iconEdgeOpacity: CGFloat = 0.3

    var body: some View {
        let corner = RoundedRectangle(cornerRadius: Self.iconCornerRadius * unit, style: .continuous)
        HStack(spacing: 8 * unit) {
            Image(.appIconMark)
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
