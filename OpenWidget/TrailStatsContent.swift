//
//  TrailStatsContent.swift
//  OpenWidget
//
//  How the Trail Stats widget is laid out: the figures in the leading seven
//  tenths, and the map in a panel that runs to the trailing edge.
//
//  **The map is in the container background, and the figures are not on
//  it.** The background is what the system rounds to the widget's corners
//  and what it takes away in StandBy and on a tinted Home Screen, so a map
//  drawn there cannot leave a square of pixels behind. Where it is taken
//  away the panel draws the trail's line alone, as the figures' content:
//  the shape of the trail survives where its map does not.
//
//  **Two layers, one layout.** The figures and the background are laid out
//  apart, each in the whole widget, so both ask one `TrailStatsLayout` where
//  the panel is.
//
//  **The margins are the system's, put back by hand.** They are switched
//  off for the widget so the panel can reach the edge, and the figures take
//  `widgetContentMargins` on the three sides that have no map.
//
//  The medium size gives up its lower lines before it clips them: text set
//  larger, or a phone whose medium widget is shorter, drops the last line
//  and then the one before it.
//

import OpenHikesShared
import SwiftUI
import WidgetKit

struct TrailStatsContent: View {
    let presentation: TrailStatsPresentation
    let map: TrailStatsMap
    let weather: SharedWeatherReading?
    let family: WidgetFamily

    @Environment(\.widgetContentMargins) private var margins
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.colorScheme) private var colorScheme

    private enum Metrics {
        /// The least the figures stand in from an edge, where the system
        /// reports a margin smaller than a Home Screen's.
        static let leastMargin: Double = 12
        /// Between the figures and the map.
        static let panelGap: Double = 8
        /// Between the heading block and what the large size puts under it.
        static let blockSpacing: Double = 12
        static let weatherInset: Double = 8
        static let glyphLineWidth: Double = 3
    }

    private var isLarge: Bool { family == .systemLarge }
    private var top: Double { max(margins.top, Metrics.leastMargin) }
    private var leading: Double { max(margins.leading, Metrics.leastMargin) }
    private var bottom: Double { max(margins.bottom, Metrics.leastMargin) }

    var body: some View {
        GeometryReader { proxy in
            let layout = TrailStatsLayout(family: family, size: proxy.size)
            if layout.isLarge {
                large(layout)
            } else {
                medium(layout)
            }
        }
        // One tap target, so one element: the trail's name, then every
        // figure the size draws.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.title)
        .accessibilityValue(
            presentation.accessibilityValue(showing: isLarge ? .grid : .lines, weather: weather)
        )
        .containerBackground(for: .widget) {
            GeometryReader { proxy in
                TrailStatsBackdrop(
                    map: map,
                    layout: TrailStatsLayout(family: family, size: proxy.size),
                    dimsCorner: weather != nil
                )
            }
        }
    }

    // MARK: Medium

    private func medium(_ layout: TrailStatsLayout) -> some View {
        HStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                mediumColumn(lines: presentation.lines)
                mediumColumn(lines: Array(presentation.lines.prefix(1)))
                mediumColumn(lines: [])
            }
            .padding(EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: Metrics.panelGap))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            panel(layout)
        }
    }

    private func mediumColumn(lines: [TrailStatsPresentation.Line]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TrailStatsHeading(presentation: presentation)
            Spacer(minLength: TrailStatsMetrics.sectionSpacing)
            if let progress = presentation.progress {
                TrailStatsProgressBar(progress: progress, tint: map.tint)
            }
            TrailStatsLines(lines: lines)
        }
    }

    // MARK: Large

    private func large(_ layout: TrailStatsLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    TrailStatsHeading(
                        presentation: presentation,
                        isLarge: true,
                        showsDetail: !presentation.gridRepeatsDetail
                    )
                    Spacer(minLength: TrailStatsMetrics.sectionSpacing)
                    if let progress = presentation.progress {
                        TrailStatsProgressBar(progress: progress, tint: map.tint)
                    }
                }
                .padding(EdgeInsets(top: top, leading: leading, bottom: 0, trailing: Metrics.panelGap))
                .frame(maxWidth: .infinity, alignment: .topLeading)

                panel(layout)
            }
            .frame(height: layout.panel.height)

            VStack(alignment: .leading, spacing: Metrics.blockSpacing) {
                TrailStatsGrid(metrics: presentation.grid, isProminent: presentation.profile == nil)
                if let profile = presentation.profile {
                    TrailStatsProfileChart(profile: profile, tint: map.tint)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .padding(EdgeInsets(top: Metrics.blockSpacing, leading: leading, bottom: bottom, trailing: leading))
        }
    }

    // MARK: The panel

    /// What stands on the panel as content: the temperature, in its corner,
    /// and the trail's line where the system has taken the map away.
    private func panel(_ layout: TrailStatsLayout) -> some View {
        ZStack(alignment: .topLeading) {
            if !showsBackground {
                // With no maps to draw on, the map view draws the line
                // alone, fitted to the panel.
                TrailMapView(
                    polyline: map.polyline,
                    basemaps: nil,
                    tint: map.tint,
                    pauseIndices: map.pauseIndices,
                    liveFix: map.liveFix,
                    lineWidth: Metrics.glyphLineWidth
                )
            }
            if let weather {
                let appearance: TrailBasemapAppearance = colorScheme == .dark ? .dark : .light
                TrailWidgetTemperature(
                    text: weather.formatted(),
                    onMap: showsBackground && map.basemaps(in: layout.panel, appearance: appearance) != nil
                )
                .padding(Metrics.weatherInset)
            }
        }
        .frame(width: layout.panel.width, height: layout.panel.height, alignment: .topLeading)
    }
}

/// The widget's background: the plain fill the figures stand on, and the map
/// in its panel.
struct TrailStatsBackdrop: View {
    let map: TrailStatsMap
    let layout: TrailStatsLayout
    /// Whether a temperature stands in the panel's corner and needs the map
    /// darkened under it.
    let dimsCorner: Bool

    @Environment(\.colorScheme) private var colorScheme

    private enum Metrics {
        static let routeLineWidth: Double = 3
        /// The panel's one inner corner, in the large size.
        static let cornerRadius: Double = 18
        static let panelFillOpacity: Double = 0.5
        static let scrimOpacity: Double = 0.45
        static let scrimClearLocation: Double = 0.42
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Rectangle().fill(.fill.tertiary)
            panel
                .frame(width: layout.panel.width, height: layout.panel.height)
                .clipShape(
                    UnevenRoundedRectangle(
                        bottomLeadingRadius: layout.isLarge ? Metrics.cornerRadius : 0,
                        style: .continuous
                    )
                )
        }
    }

    private var panel: some View {
        // None where the map there is would crop the line: the map view
        // then draws the line alone, fitted to the panel.
        let basemaps = map.basemaps(in: layout.panel, appearance: colorScheme == .dark ? .dark : .light)
        return ZStack {
            // A shade darker than the figures' ground, so the panel reads as
            // a panel before its map has rendered, and under a recording's
            // trace, which never has one.
            Rectangle().fill(.fill.tertiary.opacity(Metrics.panelFillOpacity))
            TrailMapView(
                polyline: map.polyline,
                basemaps: basemaps,
                tint: map.tint,
                pauseIndices: map.pauseIndices,
                liveFix: map.liveFix,
                lineWidth: Metrics.routeLineWidth,
                imageData: TrailWidgetBasemapImages.data(named:)
            )
            if dimsCorner, basemaps != nil {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(Metrics.scrimOpacity), location: 0),
                        .init(color: .clear, location: Metrics.scrimClearLocation),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }
}
