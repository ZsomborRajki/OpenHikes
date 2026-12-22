//
//  TrailWidgetTrailContent.swift
//  OpenWidget
//
//  The Home Screen widget when a trail is selected and nothing is being
//  recorded. Split out of TrailWidget.swift, which holds the timeline provider
//  and the entry, so that the file describing what the widget *draws* is not
//  also the file describing when it is asked to.
//
//  Its opposite number, `RecordingWidgetContent`, stays nested inside
//  `TrailWidgetEntryView`, in TrailWidgetRecordingContent.swift: the two are
//  chosen between in that view's `systemContent`, and the recording half is
//  the shorter and the more tightly bound to that choice — see the precedence
//  rule on `TrailWidgetEntry.init`.
//

import OpenHikesShared
import SwiftUI
import WidgetKit

/// The selected trail: a map, the conditions and the trail's figures across
/// the top, and the shape of its climb across the bottom, with the hiker on
/// it while there is one.
///
/// **Nothing is drawn in the middle.** The band of text that used to sit over
/// the lower third is gone, and what it said is now said by the two edges: the
/// percentage and the distance left were a sentence about a fraction, and a
/// bar is the same fact read at a glance. The map keeps the whole middle,
/// which on a 155 pt square is most of the widget.
///
/// **The bottom edge is the trail's own shape** (`TrailWidgetRibbon`), where
/// the bar was, and a line of words stands over it only while somebody is on
/// the trail (`TrailWidgetFooter`). The map says the same things in its own
/// way: the line's two ends are marked, and the way behind the hiker is drawn
/// at the line's width and the way ahead thinner.
///
/// **The ribbon is drawn with the map, in the widget's background.** The
/// system holds a widget's content in from its edges by a margin of its own
/// (`widgetContentMargins`), on top of this widget's padding, and only the
/// background reaches the edge. Drawn there, the ribbon is also measured in
/// the map's own points, against the line the map draws
/// (`TrailWidgetRibbon.height(under:within:width:)`). Where the system takes
/// the background away, in StandBy and on a tinted Home Screen, there is no
/// edge and no map, and the ribbon is drawn in the content, where the bar
/// was.
struct TrailWidgetContent: View {
    let snapshot: SharedTrailSnapshot
    let basemaps: TrailBasemapSet?
    let weather: SharedWeatherReading?
    let family: WidgetFamily
    /// The entry's date, which an arrival has to be after to be drawn.
    let now: Date

    @Environment(\.widgetContentMargins) private var margins
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.colorScheme) private var colorScheme

    /// Text treatment for the light-on-map case, the companion to ``Scrim``:
    /// the scrim darkens the map, this keeps the glyphs legible on top of it.
    private enum MapTextStyle {
        static let shadowOpacity: Double = 0.35
    }

    /// Where the map is darkened, and by how much.
    ///
    /// Both ends, so the undimmed middle is the part with the trail in it
    /// rather than the part with nothing in it. The two bands are
    /// deliberately unequal — the top carries a line of text and needs a
    /// real gradient under it, and the bottom needs only enough to keep
    /// what stands on it from vanishing over a snowfield.
    ///
    /// The bottom band grows with what stands on it, and no further: it is
    /// measured from what is drawn, so a trail nobody is on is darkened
    /// behind its ribbon alone, and only a line of words gets the darkness a
    /// line of words needs.
    private enum Scrim {
        static let topOpacity: Double = 0.5
        static let topClearLocation: Double = 0.34
        static let bottomClearLocation: Double = 0.82
        static let bottomOpacity: Double = 0.32
        static let ribbonOpacity: Double = 0.4
        static let wordsOpacity: Double = 0.52
        /// How far above what is drawn the darkening begins.
        static let fade: Double = 16
    }

    private var layout: TrailWidgetLayout { TrailWidgetLayout(family: family) }
    private var tint: Color { Color(hex: snapshot.tintHex) ?? .green }
    private var metrics: [TrailWidgetMetric] { snapshot.metrics(limit: layout.metricLimit) }
    private var footer: TrailWidgetFooter? { TrailWidgetFooter(trail: snapshot, now: now) }
    private var profile: TrailStatsProfile? { snapshot.statsProfile }

    /// Whether the ribbon is drawn with the map, on the widget's edge.
    private var ribbonIsOnTheEdge: Bool { profile != nil && showsBackground }

    /// Where the widget's foot stands, for the margins the system gives it.
    private var foot: Foot {
        Foot(
            ribbonHeight: ribbonIsOnTheEdge ? layout.ribbonHeight : nil,
            hasWords: footer != nil,
            padding: layout.padding,
            margin: margins.bottom
        )
    }

    /// Where a widget's foot stands: how far in from the bottom of the room
    /// the system leaves its content the content stops, and how far up from
    /// the widget's own bottom edge what is drawn there reaches.
    struct Foot: Equatable {
        /// The widget's own padding under its content.
        let bottomPadding: Double
        /// How far up from the widget's bottom edge the foot reaches, or
        /// nothing where it holds no more than the hairline.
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
                // The content stands on the widget's padding, as it did, and
                // holds whatever is drawn under the words.
                bottomPadding = padding
                height = margin + padding + spacing + words
            case let (ribbon?, false):
                bottomPadding = padding
                height = ribbon
            case let (ribbon?, true):
                // The words stand on the ribbon, and no lower than the
                // system's margin lets them.
                let base = max(ribbon + spacing, margin)
                bottomPadding = base - margin
                height = base + words
            }
        }
    }

    /// Whether a rendered map is actually behind the text, which is what
    /// decides between light-on-map and standard label colors.
    ///
    /// Any non-empty set resolves to *some* image for any size and
    /// appearance — that's what `image(forAspectRatio:appearance:)`'s
    /// fallback chain guarantees — so this needs no size math of its own. In
    /// the one case where it can be optimistic (the manifest survived but its
    /// files didn't, which the renderer actively prevents), the scrim below
    /// is drawn anyway and the text stays legible against it.
    private var hasMap: Bool { !(basemaps?.images.isEmpty ?? true) }

    /// Everything the one accessibility element says after the trail's name:
    /// how far along it the hiker is, then each chip in words, then the
    /// temperature. The glyphs themselves are hidden, so this is the only
    /// place any of the numbers are said — including the status line, which is
    /// no longer drawn anywhere.
    ///
    /// ``SharedTrailSnapshot/progressStatusText`` rather than `statusText`,
    /// because the length that line falls back to when there is no live fix
    /// is a chip now: the fallback would make the commonest state of a placed
    /// widget say its one number twice.
    private var accessibilityValue: WidgetSpokenValue {
        TrailWidgetSpeech.spoken(
            status: snapshot.progressStatusText,
            metrics: snapshot.metricsAccessibilityText(limit: layout.metricLimit),
            weather: weather,
            footer: footer
        )
    }

    var body: some View {
        // One tap target, so one element — and the trail's name is spoken on
        // every family even though none of them draw it any more. The widget
        // shows the shape of the trail; VoiceOver has to be told which one.
        // See ``View/trailWidgetCanvas(padding:bottomPadding:label:value:background:)``.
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

    /// What stands on the map: the top line, and the widget's foot.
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
                    // Off what is drawn under it here. A ribbon on the
                    // widget's edge is under the content's own bottom edge.
                    .padding(.bottom, ribbonIsOnTheEdge ? 0 : TrailWidgetLayout.footerSpacing)
            }
            if let profile {
                // On the widget's edge the ribbon is drawn with the map
                // (`backdrop`). With no background there is no edge to stand
                // it on, and no line under it to stay clear of.
                if !showsBackground {
                    ribbon(profile, sideInset: 0)
                        .frame(height: layout.ribbonHeight)
                }
            } else if let fraction = snapshot.progressFraction {
                // A route with no heights has no shape to draw its progress
                // on, and keeps the hairline: coverage while a walk is under
                // way, position otherwise.
                TrailWidgetProgressBar(fraction: fraction, tint: tint, onMap: hasMap)
            }
        }
        .shadow(color: .black.opacity(hasMap ? MapTextStyle.shadowOpacity : 0), radius: 2, y: 1)
    }

    private func ribbon(_ profile: TrailStatsProfile, sideInset: Double) -> TrailWidgetRibbon {
        TrailWidgetRibbon(
            profile: profile,
            wayBehind: snapshot.wayBehind,
            tint: tint,
            onMap: hasMap,
            sideInset: sideInset
        )
    }

    /// The map, with the trail on it.
    var map: TrailMapView {
        TrailMapView(
            polyline: snapshot.polyline,
            basemaps: basemaps,
            tint: tint,
            pauseIndices: snapshot.pauseIndices,
            liveFix: snapshot.liveFix?.coordinate,
            lineWidth: layout.routeLineWidth,
            ends: .both,
            wayBehind: snapshot.wayBehind,
            imageData: TrailWidgetBasemapImages.data(named:)
        )
    }

    /// The ribbon on the bottom edge of a widget of `size`, and how tall it
    /// stands there: under the line ``map`` draws at that size.
    ///
    /// - Parameter sideInset: where the widget's content begins, in from
    ///   its two sides, which is where the route does.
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

    /// What the widget's canvas holds under ``foreground``: the map with the
    /// trail on it, the scrim over a rendered one, and the ribbon on its
    /// bottom edge.
    @ViewBuilder var backdrop: some View {
        map
        // A rendered map frames the trail with room of its own. The line
        // drawn alone is fitted to whatever it is given, so it is given the
        // widget less its foot, and as much off its head to stay in the
        // middle: clear of the ribbon and the bottom line, and no further
        // under the top line than it was.
        .padding(.vertical, hasMap ? 0 : foot.height)

        if hasMap {
            GeometryReader { proxy in scrim(height: proxy.size.height) }
        }
        if let profile {
            // Measured where it is drawn: in the widget's own points, under
            // the line the map above has just been asked to draw.
            GeometryReader { proxy in
                let edge = edgeRibbon(
                    profile,
                    in: proxy.size,
                    sideInset: margins.leading + layout.padding,
                    appearance: colorScheme == .dark ? .dark : .light
                )
                edge.ribbon
                    .frame(height: edge.height)
                    .shadow(color: .black.opacity(hasMap ? MapTextStyle.shadowOpacity : 0), radius: 2, y: 1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    /// Darkens only the two bands something is drawn in, so the middle of the
    /// map — where the trail is — keeps its own contrast.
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

    /// Where the bottom band begins, as a share of the widget's height, and
    /// how dark its foot is: the hairline's band for a widget that draws
    /// nothing taller, and otherwise from just above what is drawn.
    ///
    /// Never above the middle of the widget, whatever the sizes say: the top
    /// band ends above it, and the map is owed what is left between them.
    ///
    /// - Parameter foot: how far up from the widget's bottom edge what is
    ///   drawn reaches.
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
