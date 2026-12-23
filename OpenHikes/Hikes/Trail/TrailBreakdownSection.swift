//
//  TrailBreakdownSection.swift
//  OpenHikes
//
//  How a ``TrailBreakdown`` is drawn: a stacked bar, a legend, and the
//  footnote that says how much of the route the measurement covers. Drawn
//  once for surface and difficulty, which are measured once.
//

import Foundation
import SwiftUI

/// What drawing a breakdown needs from its category, on top of what measuring
/// one needs.
nonisolated protocol TrailCategoryPresentation: TrailCategory {
    /// Chart tint. Gray is reserved for the two cases that stand for missing
    /// data.
    var color: Color { get }
    var displayName: String { get }
    var summary: String { get }
}

/// A plain enum rather than static members on the views, because a generic
/// type cannot hold a stored static property.
nonisolated enum TrailBreakdownMetrics {
    static let unmappedOpacity = 0.3
    /// Above this surveyed fraction, the footnote drops the coverage caveat:
    /// the shortfall is smaller than the rounding of the percentages.
    static let fullCoverageThreshold = 0.995
    static let barHeight: CGFloat = 14
    static let swatchSize: CGFloat = 10
    /// It rounds an exact half to even, where
    /// ``WidgetFormat/percent(_:locale:)`` rounds it up.
    static let percentStyle = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))
}

/// A measured breakdown, drawn. A route the analysis cannot describe has no
/// section at all, which is the caller's to decide.
///
/// The container carries no identifier: SwiftUI pushes one down onto every
/// descendant, and takes the bar's own away.
struct TrailBreakdownSection<Category: TrailCategoryPresentation>: View {
    let breakdown: TrailBreakdown<Category>
    let title: String
    /// Who measured this, as a sentence with no full stop: the footnote ends it
    /// or goes on.
    let source: String
    /// Passed in rather than derived from ``title``, which is a display string.
    let identifier: String
    /// Smaller where the breakdown shares a card with another: see
    /// ``HikeTrailSection``.
    var titleFont: Font = .headline

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(titleFont)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            TrailBreakdownBar(
                shares: breakdown.shares,
                label: String(localized: "\(title) breakdown"),
                identifier: identifier
            )
            VStack(spacing: 8) {
                ForEach(breakdown.shares) { share in
                    TrailBreakdownLegendRow(share: share)
                }
            }
            Text(footnote)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var footnote: String {
        let surveyed = breakdown.surveyedFraction
        guard surveyed < TrailBreakdownMetrics.fullCoverageThreshold else { return "\(source)." }
        let formatted = surveyed.formatted(TrailBreakdownMetrics.percentStyle)
        return String(localized: "\(source), which describes \(formatted) of this route.")
    }
}

// MARK: - Bar

struct TrailBreakdownBar<Category: TrailCategoryPresentation>: View {
    let shares: [TrailBreakdown<Category>.Share]
    let label: String
    let identifier: String

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(
                    Array(zip(shares, widths(in: proxy.size.width))),
                    id: \.0.id
                ) { share, width in
                    Rectangle()
                        .fill(share.category.color)
                        .frame(width: width)
                }
            }
        }
        .frame(height: TrailBreakdownMetrics.barHeight)
        // A track under the segments, so a share drawn at a low alpha — the
        // unmapped one — reads as a light band rather than as a hole with the
        // map showing through it. See ``Color/contentSurface``.
        .background(Color.contentSurface)
        .clipShape(.capsule)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier(identifier)
    }

    /// Rounded to whole points, with the final share taking whatever is left
    /// rather than its own rounded share — otherwise a bar of six segments can
    /// end a few points short of the capsule it is clipped to, and the gap
    /// reads as a seventh, unlabelled category.
    private func widths(in total: CGFloat) -> [CGFloat] {
        var remaining = max(total, 0)
        var result: [CGFloat] = []
        result.reserveCapacity(shares.count)
        for (index, share) in shares.enumerated() {
            guard index < shares.count - 1 else {
                result.append(remaining)
                break
            }
            let width = min((total * share.fraction).rounded(), remaining)
            result.append(max(width, 0))
            remaining -= max(width, 0)
        }
        return result
    }

    private var accessibilityValue: String {
        shares
            .map { share in
                let percent = share.fraction.formatted(TrailBreakdownMetrics.percentStyle)
                return "\(percent) \(share.category.displayName)"
            }
            .formatted(.list(type: .and))
    }
}

// MARK: - Legend

struct TrailBreakdownLegendRow<Category: TrailCategoryPresentation>: View {
    let share: TrailBreakdown<Category>.Share

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(share.category.color)
                .frame(width: TrailBreakdownMetrics.swatchSize, height: TrailBreakdownMetrics.swatchSize)
            VStack(alignment: .leading, spacing: 1) {
                Text(share.category.displayName)
                    .font(.subheadline)
                Text(share.category.summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(share.fraction.formatted(TrailBreakdownMetrics.percentStyle))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                Text(
                    Measurement(value: share.meters, unit: UnitLength.meters)
                        .formatted(
                            .measurement(width: .abbreviated, usage: .road)
                        )
                )
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
