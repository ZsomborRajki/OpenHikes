//
//  TotalsDistanceCard.swift
//  OpenHikes
//
//  The year's distance, the first card of *Totals*: the figure, last year's
//  beside it, and the months under both. Each figure's dot is the color its
//  bars are drawn in, so the figures are the chart's legend.
//

import Charts
import SwiftUI

struct TotalsDistanceCard: View {
    let totals: LibraryTotals

    @Environment(\.locale) private var locale

    var body: some View {
        TotalsDistanceCardContents(totals: totals, plot: TotalsMonthPlot(totals: totals, locale: locale))
    }
}

/// The card, with the month under the finger. Apart from the view that makes
/// the plot, so that a move of the finger never makes it again: see
/// ``TotalsMonthPlot``.
private struct TotalsDistanceCardContents: View {
    private static let figureSpacing: CGFloat = 14

    let totals: LibraryTotals
    let plot: TotalsMonthPlot

    /// A ``LibraryTotals/Month/chartKey``. Kept here and not by the screen,
    /// because every move of the finger writes it.
    @State private var selection: String?
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let readout = TotalsDistanceReadout(totals: totals, selectedKey: selection, locale: locale)
        VStack(alignment: .leading, spacing: Self.figureSpacing) {
            VStack(alignment: .leading, spacing: TotalsMetrics.headingSpacing) {
                TotalsCardHeading(title: "Distance", systemImage: TotalsGlyph.distance, detail: readout.month)
                figures {
                    TotalsYearFigure(side: readout.thisYear, series: .thisYear)
                    if let lastYear = readout.lastYear {
                        TotalsYearFigure(side: lastYear, series: .lastYear)
                    }
                }
            }
            TotalsMonthChart(plot: plot, selection: $selection)
        }
        .totalsCard()
    }

    /// Side by side, each in its own half so that neither moves as the other's
    /// digits change. One over the other at an accessibility text size.
    private var figures: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: TotalsMetrics.headingSpacing))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: TotalsMetrics.cardSpacing))
    }
}

/// Which year a figure or a bar is. Never told by color alone: each figure
/// names its year, and every bar speaks its own.
enum TotalsSeries {
    case lastYear
    case thisYear

    /// How much of the text color last year's gray is: enough to stand 3:1 off
    /// the card, the least WCAG 2.2 allows a bar that carries a comparison.
    /// Measured on iOS 27.2, a bar stands 4.2:1 off its card on a light sheet
    /// pulled up, 4.0:1 at half height, and 3.6:1 on a dark sheet pulled up.
    ///
    /// A dark sheet at half height over a pale map is the one place it does not
    /// reach. The glass is itself mid-gray there, a bar measures 1.6:1, and so
    /// do this year's. A lighter gray cannot stand 3:1 off that card, and a
    /// darker one would be lost with the sheet pulled up.
    static func lastYearOpacity(in scheme: ColorScheme) -> Double {
        scheme == .dark ? darkLastYearOpacity : lightLastYearOpacity
    }

    private static let lightLastYearOpacity = 0.6
    private static let darkLastYearOpacity = 0.5

    /// Last year's gray is the text color thinned. Bars in `Color.gray` cannot
    /// be told from the mid-gray card a dark sheet's glass makes over a pale
    /// map.
    func color(in scheme: ColorScheme) -> Color {
        switch self {
        case .lastYear: .primary.opacity(Self.lastYearOpacity(in: scheme))
        case .thisYear: .accentColor
        }
    }
}

private struct TotalsYearFigure: View {
    private static let dotSize: CGFloat = 8
    private static let labelSpacing: CGFloat = 5

    let side: TotalsDistanceReadout.Side
    let series: TotalsSeries

    @Environment(\.colorScheme) private var colorScheme

    /// `nil` for a month the year does not have.
    private var figure: TotalsReading? { side.meters.map { .distance($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TotalsFigure(
                figure: figure?.drawn ?? "—",
                scale: series == .thisYear ? .hero : .card,
                isQuiet: series == .lastYear
            )
            HStack(spacing: Self.labelSpacing) {
                Circle()
                    .fill(series.color(in: colorScheme))
                    .frame(width: Self.dotSize, height: Self.dotSize)
                    .accessibilityHidden(true)
                Text(verbatim: side.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A year and its distance are one fact, not two stops.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: side.label))
        .accessibilityValue(figure?.spoken ?? "—")
        .accessibilityIdentifier(series == .thisYear ? "library-totals-this-year" : "library-totals-last-year")
    }
}

/// Distance by month, this year beside last. Its body runs for every month the
/// finger passes over, so it works nothing out: the selection only dims the
/// other months.
private struct TotalsMonthChart: View {
    /// A month drawn alone fills less of its column than a pair, so a year
    /// without a last year is not a row of slabs.
    private static let pairedWidth = 0.8
    private static let singleWidth = 0.56
    private static let cornerRadius: CGFloat = 3
    private static let height: CGFloat = 180
    /// Every month but the one under the finger.
    private static let unselectedOpacity = 0.3
    /// An axis from nothing to nothing would draw no lines at all.
    private static let emptyAxisTop = 10.0
    private static let axisLineCount = 4

    let plot: TotalsMonthPlot
    @Binding var selection: String?
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Chart(plot.bars) { bar in
            BarMark(
                x: .value("Month", bar.column),
                y: .value("Distance", bar.value),
                width: .ratio(plot.showsLastYear ? Self.pairedWidth : Self.singleWidth)
            )
            .foregroundStyle(by: .value("Year", bar.series))
            .position(by: .value("Year", bar.series))
            .opacity(selection == nil || selection == bar.column ? 1 : Self.unselectedOpacity)
            .clipShape(
                UnevenRoundedRectangle(topLeadingRadius: Self.cornerRadius, topTrailingRadius: Self.cornerRadius)
            )
            .accessibilityLabel("\(bar.spokenMonth) \(bar.series)")
            .accessibilityValue(bar.spokenDistance)
        }
        .chartForegroundStyleScale([
            plot.lastYear: TotalsSeries.lastYear.color(in: colorScheme),
            plot.thisYear: TotalsSeries.thisYear.color(in: colorScheme),
        ])
        // The figures over the chart name the two colors.
        .chartLegend(.hidden)
        .emptyChartAxis(plot.isEmpty ? Self.emptyAxisTop : nil)
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let key = value.as(String.self), let label = plot.columnLabels[key] {
                        Text(label)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: Self.axisLineCount)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let distance = value.as(Double.self) {
                        Text(TotalsFormat.axisDistance(distance, in: plot.unit, locale: locale))
                    }
                }
            }
        }
        .chartXSelection(value: $selection)
        .frame(height: Self.height)
        .accessibilityIdentifier("library-month-chart")
    }
}

private extension View {
    /// A chart with bars keeps the axis Swift Charts rounds for them.
    @ViewBuilder
    func emptyChartAxis(_ top: Double?) -> some View {
        if let top {
            chartYScale(domain: 0...top)
        } else {
            self
        }
    }
}
