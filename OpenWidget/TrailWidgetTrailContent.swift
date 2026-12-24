//
//  TrailWidgetTrailContent.swift
//  OpenWidget
//
//  The Home Screen widget when a trail is selected and nothing is being
//  recorded. `TrailWidgetEntryView` chooses between this and
//  `RecordingWidgetContent`.
//

import OpenHikesShared
import SwiftUI
import WidgetKit

/// The selected trail: a map with the trail's figures across the top, and the
/// shape of its climb across the bottom.
///
/// **Nothing is drawn in the middle**, which is the trail's. A line of words
/// stands over the ribbon only while somebody is on the trail
/// (`TrailWidgetFooter`).
///
/// **The ribbon is drawn with the map, in the widget's background.** The system
/// holds a widget's content in from its edges by `widgetContentMargins`, on top
/// of this widget's padding, and only the background reaches the edge. Drawn
/// there, the ribbon is also measured in the map's own points
/// (`TrailWidgetRibbon.height(under:within:width:)`). StandBy and a tinted Home
/// Screen take the background away, and the ribbon is then drawn in the content.
struct TrailWidgetContent: View {
    let snapshot: SharedTrailSnapshot
    let basemaps: TrailBasemapSet?
    let weather: SharedWeatherReading?
    let family: WidgetFamily
    /// The entry's date. An arrival is drawn only when it is after this.
    let now: Date

    @Environment(\.widgetContentMargins) private var margins
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.colorScheme) private var colorScheme

    /// Keeps the glyphs legible on the map ``Scrim`` has darkened.
    private enum MapTextStyle {
        static let shadowOpacity: Double = 0.35
    }

    /// Where the map is darkened, and by how much: at both ends, so that the
    /// middle keeps its contrast. The top carries text and needs a real gradient.
    /// The bottom band is measured from what stands on it, so a trail nobody is
    /// on is darkened behind its ribbon alone.
    private enum Scrim {
        static let topOpacity: Double = 0.5
        static let topClearLocation: Double = 0.34
        static let bottomClearLocation: Double = 0.82
        static let bottomOpacity: Double = 0.32
        static let ribbonOpacity: Double = 0.4
        static let wordsOpacity: Double = 0.52
        static let fade: Double = 16
    }

    private var layout: TrailWidgetLayout { TrailWidgetLayout(family: family) }
    private var metrics: [TrailWidgetMetric] { snapshot.metrics(limit: layout.metricLimit) }
    private var footer: TrailWidgetFooter? { TrailWidgetFooter(trail: snapshot, now: now) }
    private var profile: TrailStatsProfile? { snapshot.statsProfile }

    private var ribbonIsOnTheEdge: Bool { profile != nil && showsBackground }

    private var foot: Foot {
        Foot(
            ribbonHeight: ribbonIsOnTheEdge ? layout.ribbonHeight : nil,
            hasWords: footer != nil,
            padding: layout.padding,
            margin: margins.bottom
        )
    }

    /// How far in from the bottom of the room the system leaves its content the
    /// content stops, and how far up from the widget's own bottom edge what is
    /// drawn there reaches.
    struct Foot: Equatable {
        let bottomPadding: Double
        /// Up from the widget's bottom edge, and nothing where the foot holds no
        /// more than the hairline.
        let height: Double

        /// - Parameters:
        ///   - ribbonHeight: how tall a ribbon on the widget's bottom edge
        ///     may stand, or `nil` with none there.
        ///   - margin: the system's margin under the widget's content.
        init(ribbonHeight: Double?, hasWords: Bool, padding: Double, margin: Double) {
            let spacing = TrailWidgetLayout.footerSpacing, words = TrailWidgetLayout.footerHeight
            switch (ribbonHeight, hasWords) {
            case (nil, false):
                bottomPadding = padding
                height = 0
            case (nil, true):
                // The content stands on the widget's padding, and holds whatever is
                // drawn under the words.
                bottomPadding = padding
                height = margin + padding + spacing + words
            case let (ribbon?, false):
                bottomPadding = padding
                height = ribbon
            case let (ribbon?, true):
                // The words stand on the ribbon, and no lower than the system's
                // margin lets them.
                let base = max(ribbon + spacing, margin)
                bottomPadding = base - margin
                height = base + words
            }
        }
    }

    /// Whether a rendered map is behind the text, which decides its colors.
    ///
    /// Any set that is not empty gives *some* image for every size and appearance
    /// (`image(forAspectRatio:appearance:)`). Where the manifest outlived its
    /// files, the scrim is drawn anyway and keeps the text legible.
    private var hasMap: Bool { !(basemaps?.images.isEmpty ?? true) }

    /// ``SharedTrailSnapshot/spokenProgressStatusText(locale:)`` and not the whole
    /// status, for the reason ``TrailWidgetSpeech`` gives.
    private var accessibilityValue: WidgetSpokenValue {
        TrailWidgetSpeech.spoken(
            status: snapshot.spokenProgressStatusText(),
            metrics: TrailWidgetMetric.accessibilityText(for: metrics),
            weather: weather,
            footer: footer
        )
    }

    var body: some View {
        // The name is spoken and never drawn: the widget shows the shape of the
        // trail, and VoiceOver has to be told which one.
        foreground
            .trailWidgetCanvas(
                padding: layout.padding,
                bottomPadding: foot.bottomPadding,
                label: snapshot.title,
                value: accessibilityValue
            ) {
                backdrop
            }
    }

    var foreground: some View {
        VStack(alignment: .leading, spacing: 0) {
            TrailWidgetHeaderRow(metrics: metrics, onMap: hasMap) {
                if let weather {
                    TrailWidgetTemperature(text: weather.formatted(), onMap: hasMap)
                }
            }

            Spacer(minLength: 0)

            if let footer {
                TrailWidgetFooterLine(footer: footer, onMap: hasMap)
                    // Off what is drawn under it here. A ribbon on the widget's edge is
                    // under the content's own bottom edge.
                    .padding(.bottom, ribbonIsOnTheEdge ? 0 : TrailWidgetLayout.footerSpacing)
            }
            if let profile {
                // With no background there is no edge to stand on, and no line above
                // to stay clear of.
                if !showsBackground {
                    ribbon(profile, sideInset: 0)
                        .frame(height: layout.ribbonHeight)
                }
            } else if let fraction = snapshot.progressFraction {
                // Coverage while a walk is under way, and position otherwise.
                TrailWidgetProgressBar(fraction: fraction, tint: snapshot.tint, onMap: hasMap)
            }
        }
        .shadow(color: .black.opacity(hasMap ? MapTextStyle.shadowOpacity : 0), radius: 2, y: 1)
    }

    private func ribbon(_ profile: TrailStatsProfile, sideInset: Double) -> TrailWidgetRibbon {
        TrailWidgetRibbon(
            profile: profile,
            wayBehind: snapshot.wayBehind,
            tint: snapshot.tint,
            onMap: hasMap,
            sideInset: sideInset
        )
    }

    var map: TrailMapView {
        TrailMapView(
            polyline: snapshot.polyline,
            basemaps: basemaps,
            tint: snapshot.tint,
            pauseIndices: snapshot.pauseIndices,
            liveFix: snapshot.liveFix?.coordinate,
            lineWidth: layout.routeLineWidth,
            ends: .both,
            wayBehind: snapshot.wayBehind,
            imageData: TrailWidgetBasemapImages.data(named:)
        )
    }

    /// The ribbon on the bottom edge of a widget of `size`, and how tall it
    /// stands there, under the line ``map`` draws at that size.
    ///
    /// - Parameter sideInset: where the widget's content begins, in from its two
    ///   sides, and so where the route does.
    func edgeRibbon(
        _ profile: TrailStatsProfile,
        in size: CGSize,
        sideInset: Double,
        appearance: TrailBasemapAppearance
    ) -> (ribbon: TrailWidgetRibbon, height: Double) {
        let ribbon = ribbon(profile, sideInset: sideInset)
        return (ribbon, ribbon.height(
            under: map.lineRoom(in: size, appearance: appearance),
            within: layout.leastRibbonHeight...layout.ribbonHeight,
            width: size.width
        ))
    }

    /// What the widget's canvas holds under ``foreground``.
    @ViewBuilder var backdrop: some View {
        map
        // A rendered map frames the trail with room of its own. The line drawn
        // alone fills whatever it is given, so it is given the widget less its
        // foot, and as much off its head to stay in the middle.
        .padding(.vertical, hasMap ? 0 : foot.height)

        if hasMap {
            GeometryReader { proxy in scrim(height: proxy.size.height) }
        }
        if let profile {
            // Measured where it is drawn, in the widget's own points.
            GeometryReader { proxy in
                let edge = edgeRibbon(
                    profile,
                    in: proxy.size,
                    sideInset: margins.leading + layout.padding,
                    appearance: TrailBasemapAppearance(colorScheme)
                )
                edge.ribbon
                    .frame(height: edge.height)
                    .shadow(color: .black.opacity(hasMap ? MapTextStyle.shadowOpacity : 0), radius: 2, y: 1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    private func scrim(height: Double) -> some View {
        let bottom = Self.bottomScrim(foot: foot.height, hasWords: footer != nil, height: height)
        return LinearGradient(
            stops: [
                .init(color: .black.opacity(Scrim.topOpacity), location: 0),
                .init(color: .clear, location: Scrim.topClearLocation),
                .init(color: .clear, location: bottom.clearLocation),
                .init(color: .black.opacity(bottom.opacity), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Where the bottom band begins, as a share of the widget's height, and how
    /// dark its foot is. Never above the middle, because the top band ends above
    /// it, and the map is owed what is left between them.
    ///
    /// - Parameter foot: how far up from the widget's bottom edge what is drawn
    ///   reaches, and zero for the hairline alone.
    static func bottomScrim(
        foot: Double,
        hasWords: Bool,
        height: Double
    ) -> (clearLocation: Double, opacity: Double) {
        guard foot > 0, height > 0 else { return (Scrim.bottomClearLocation, Scrim.bottomOpacity) }
        let drawn = 1 - (foot + Scrim.fade) / height
        return (
            min(Scrim.bottomClearLocation, max(Self.middle, drawn)),
            hasWords ? Scrim.wordsOpacity : Scrim.ribbonOpacity
        )
    }

    private static let middle = 0.5
}
