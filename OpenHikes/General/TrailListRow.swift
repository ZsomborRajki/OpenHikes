//
//  TrailListRow.swift
//  OpenHikes
//
//  The row shape every list in this app uses: a small mark on the left, a
//  title with an optional badge and a subtitle beside it, and a chevron at the
//  end.
//
//  Three lists draw it — the library, a trail's history, and the community
//  search results — and they drew it three times. The measurements agreed by
//  hand: a 38-point leading mark, twelve points to the text, two between the
//  two lines, six between a badge and the subtitle, a capsule at 0.22 of the
//  tint, and a subheadline semibold chevron in tertiary. Any one of those
//  drifting is a list that looks like two lists.
//
//  ## One accessibility element, spoken from the row's own words
//
//  Every row here is a single tap target, so it is a single element:
//  `.combine` rather than four stops that say a symbol, a badge and a chevron
//  before reaching the subtitle. `AccessibilityUITests` and
//  `AccessibilityLabelUITests` hold every composite row in the app to that.
//
//  Combining speaks the text that is drawn, which is right where the drawn
//  text is words and wrong where it is abbreviations — "50% hiked · 4m 12s"
//  is a line to read, not a sentence to hear. So a row whose subtitle is
//  shorthand passes `spokenSubtitle`, and the combined label is built from
//  that instead. It is the same treatment for all three rows and not a fourth
//  exception: what differs is the words, which is what a label is for.
//
//  The leading view is the caller's, because it is the one genuinely
//  different part — a hike's own line on its tint, a shared hike's on its
//  own (``TrailLineTile`` for both), a coverage ring — and it is hidden from
//  VoiceOver here rather than there, so a new leading view cannot forget to
//  be.
//
//  A row can also end with a coverage ring, before its chevron: the
//  library's history leads a walk's row with its trail's line, so how much
//  of the trail the walk covered goes at the other end
//  (``TrailListRow/coverage``). It is hidden as the leading mark is.
//

import OpenHikesShared
import SwiftUI

/// The two figures a row and its leading view have to agree about.
///
/// Their own type because ``TrailListRow`` is generic over what it leads with,
/// and a generic type cannot hold a static stored property. The same shape
/// ``PhotoCalloutMetrics`` takes, for a version of the same reason.
enum TrailListRowMetrics {
    /// The mark on the left, in points square.
    ///
    /// Sized and hidden by the row: it is decoration in every list that has
    /// one, and what it says is said again in words by the title or the
    /// subtitle.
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

    /// How much colour a badge carries behind its label.
    ///
    /// Raised with everything else that was drawn at an alpha chosen against
    /// the sheet's old glass — see ``Color/contentSurface``. The capsule is
    /// decoration rather than the signal (the label inside it is the tint at
    /// full strength), so this only has to be visible, not legible.
    static let badgeOpacity: Double = 0.22
}

/// A word about a row's state, in the row's own colour.
///
/// Outside ``TrailListRow`` so that it can be named without saying what the
/// row leads with.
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
    /// Draws the chevron and the selection trait in this colour when set —
    /// being the row the map is drawing is otherwise carried by colour alone.
    var selectionTint: Color?
    /// A coverage ring before the chevron — see the file header.
    var coverage: TrailCoverage?
    /// How many lines the subtitle may take: one, unless the row says more.
    /// A history row's is three figures beside a ring, and the side panel
    /// has no room for them on one line.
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
/// all of the trail: what a trail's History leads each walk with, and what
/// the library's history ends a walk's row with.
struct TrailCoverageRing: View {
    private static let ringWidth: CGFloat = 4
    /// The unwalked part of the coverage ring.
    ///
    /// It is the half of the ring that says what the walked part is a
    /// fraction *of*, so a track that disappears into the sheet leaves an arc
    /// with nothing to read it against — see ``Color/contentSurface``.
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
/// the line begins.
///
/// It was a symbol in a circle, the same symbol on every row of a list, so
/// the mark said nothing about a row but its colour. The colour stays,
/// because it is how a row is matched to the line and the pin the map draws
/// for the same trail, and the symbol gives way to the one drawing no other
/// row has. A tile rather than a circle, by the owner's decision, and because
/// a line fitted to a square uses a square's corners.
///
/// The line is handed in already fitted (``HikeLineSketch``), by a leaf of
/// the row's own that reads it — ``HikeRowMark``, ``CommunityRowMark`` — so a
/// line landing redraws the tile and nothing above it. Until there is one the
/// tile carries `standIn`, which the line fades in over.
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
        // Decoration: what it says is said again in words by the row's
        // title or subtitle, and ``TrailListRow`` hides the leading view
        // anyway. Stated here too so the tile is safe wherever it goes.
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
