//
//  TrailListRow.swift
//  OpenHikes
//
//  The one row shape the lists of trails and walks share: a mark on the left,
//  a title with an optional badge and a subtitle beside it, and a chevron at
//  the end, with a coverage ring before it where the row has one.
//
//  A row is one tap target, so it is one accessibility element, which speaks
//  the text that is drawn. A row whose subtitle is shorthand, such as "50%
//  hiked · 4m 12s", passes `spokenSubtitle`.
//

import OpenHikesShared
import SwiftUI

/// The figures a row and its leading view agree about. Apart from
/// ``TrailListRow``, because a generic type cannot hold a static stored
/// property.
enum TrailListRowMetrics {
    /// The mark on the left, in points square. The row sizes it, and hides it
    /// from VoiceOver.
    static let leadingSize: CGFloat = 38

    /// The corner of a ``TrailLineTile``, a quarter of ``leadingSize``.
    static let tileCornerRadius: CGFloat = 9.5
    /// The clear edge between a tile and the square its line is fitted to.
    static let tileInset: CGFloat = 7
    /// How wide a tile's line is drawn.
    static let tileLineWidth: CGFloat = 2
    /// The dot where a tile's line begins, a little over two lines across.
    static let tileStartDotSize: CGFloat = 4.5
    /// The symbol a tile carries while it has no line, in points.
    static let tileSymbolSize: CGFloat = 17
    /// How long a line takes to come up over what stood in for it.
    static let tileFadeSeconds: Double = 0.2

    /// How much colour a badge carries behind its label. The capsule is
    /// decoration, so it has to be visible, not legible.
    static let badgeOpacity: Double = 0.22
}

/// A word about a row's state, in the row's own colour. Outside
/// ``TrailListRow`` so that it can be named without saying what the row leads
/// with.
struct TrailListBadge {
    let title: String
    let tint: Color
}

/// One row in a list of trails or walks.
struct TrailListRow<Leading: View>: View {
    let title: String
    var badge: TrailListBadge?
    let subtitle: String
    /// What to say instead of `subtitle`, where the drawn form is shorthand.
    var spokenSubtitle: String?
    /// Draws the chevron in this colour and adds the selection trait, without
    /// which the row the map is drawing is told by colour alone.
    var selectionTint: Color?
    /// A coverage ring before the chevron.
    var coverage: TrailCoverage?
    /// How many lines the subtitle may take. A history row's is three figures
    /// beside a ring, and the side panel has no room for them on one.
    var subtitleLines = 1
    let identifier: String
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(spacing: 12) {
            leading
                .frame(width: TrailListRowMetrics.leadingSize, height: TrailListRowMetrics.leadingSize)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                HStack(spacing: 6) {
                    if let badge {
                        Text(badge.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(badge.tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(badge.tint.opacity(TrailListRowMetrics.badgeOpacity), in: Capsule())
                    }
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(spokenSubtitle ?? subtitle)
                }
                .lineLimit(subtitleLines)
            }

            Spacer()

            if let coverage {
                TrailCoverageRing(coverage: coverage)
                    .frame(width: TrailListRowMetrics.leadingSize, height: TrailListRowMetrics.leadingSize)
                    .accessibilityHidden(true)
            }

            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(chevronStyle)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selectionTint == nil ? [] : [.isSelected])
        .accessibilityIdentifier(identifier)
    }

    private var chevronStyle: AnyShapeStyle {
        selectionTint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.tertiary)
    }
}

/// How much of a trail a walk covered, in the trail's colour.
struct TrailCoverage {
    /// From 0 to 1.
    let fraction: Double
    let tint: Color
}

/// A walk's coverage as a ring, so a row reads at a glance as half, most, or
/// all of the trail.
struct TrailCoverageRing: View {
    private static let ringWidth: CGFloat = 4
    /// The unwalked part of the ring, which has to stay visible for the walked
    /// part to read as a fraction of it.
    private static let ringTrackOpacity = 0.3

    let coverage: TrailCoverage

    var body: some View {
        ZStack {
            Circle()
                .stroke(coverage.tint.opacity(Self.ringTrackOpacity), lineWidth: Self.ringWidth)
            Circle()
                .trim(from: 0, to: coverage.fraction)
                .stroke(coverage.tint, style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(WidgetFormat.wholePercent(coverage.fraction))")
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
        }
    }
}

/// The tile a hike's row and a shared hike's row lead with: the row's own
/// line, in white on a rounded tile of the row's own colour, with a dot where
/// the line begins. The colour is how a row is matched to the line and the pin
/// the map draws. A tile rather than a circle, by the owner's decision.
///
/// The line is handed in already fitted (``HikeLineSketch``) by a leaf of the
/// row's own that reads it, so a line landing redraws the tile and nothing
/// above it. Until there is one the tile carries `standIn`.
struct TrailLineTile<StandIn: View>: View {
    let sketch: HikeLineSketch?
    let tint: Color
    /// What the tile carries while it has no line: nothing, or a
    /// ``TrailLineTileSymbol``.
    @ViewBuilder let standIn: StandIn

    var body: some View {
        ZStack {
            if let sketch {
                ZStack {
                    HikeLineSketchLine(sketch: sketch)
                        .stroke(
                            .white,
                            style: StrokeStyle(
                                lineWidth: TrailListRowMetrics.tileLineWidth,
                                lineCap: .round,
                                lineJoin: .round
                            )
                        )
                    HikeLineSketchStart(sketch: sketch, size: TrailListRowMetrics.tileStartDotSize)
                        .fill(.white)
                }
                .transition(.opacity)
            } else {
                standIn
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: TrailListRowMetrics.tileFadeSeconds), value: sketch == nil)
        .padding(TrailListRowMetrics.tileInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            tint,
            in: RoundedRectangle(cornerRadius: TrailListRowMetrics.tileCornerRadius, style: .continuous)
        )
        // Decoration. ``TrailListRow`` hides the leading view anyway, and this
        // keeps the tile safe wherever it goes.
        .accessibilityHidden(true)
    }
}

/// A symbol as a ``TrailLineTile`` carries it in place of a line.
struct TrailLineTileSymbol: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: TrailListRowMetrics.tileSymbolSize, weight: .semibold))
            .foregroundStyle(.white)
            // Decoration, as the tile it stands on is.
            .accessibilityHidden(true)
    }
}
