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
//  chosen between in one `switch` there, and the recording half is the
//  shorter and the more tightly bound to that choice — see the precedence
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
/// the bar was, and a line of words stands on it only while somebody is on
/// the trail (`TrailWidgetFooter`). The map says the same things in its own
/// way: the line's two ends are marked, and the way behind the hiker is drawn
/// at the line's width and the way ahead thinner.
struct TrailWidgetContent: View {
    let snapshot: SharedTrailSnapshot
    let basemaps: TrailBasemapSet?
    let weather: SharedWeatherReading?
    let family: WidgetFamily
    /// The entry's date, which an arrival has to be after to be drawn.
    let now: Date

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

    /// How far up from the widget's bottom edge its foot reaches: the
    /// ribbon, which stands on the edge, and the bottom line while there is
    /// one, which stands on the ribbon or on the widget's padding, whichever
    /// is the taller.
    private var footHeight: Double {
        let ribbon = profile == nil ? 0 : layout.ribbonHeight
        guard footer != nil else { return ribbon }
        return max(ribbon, layout.padding) + TrailWidgetLayout.footerSpacing + TrailWidgetLayout.footerHeight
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
    private var accessibilityValue: String {
        TrailWidgetSpeech.value(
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
        // See ``View/trailWidgetCanvas(padding:label:value:background:)``.
        foreground
            .trailWidgetCanvas(
                padding: layout.padding,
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
                    .padding(.bottom, TrailWidgetLayout.footerSpacing)
            }
            if let profile {
                TrailWidgetRibbon(
                    profile: profile,
                    wayBehind: snapshot.wayBehind,
                    tint: tint,
                    onMap: hasMap,
                    sideInset: layout.padding
                )
                .frame(height: layout.ribbonHeight)
                // Through the widget's padding, to its bottom edge and its
                // two sides: the room a rendered map leaves under its trail.
                .padding(.horizontal, -layout.padding)
                .padding(.bottom, -layout.padding)
            } else if let fraction = snapshot.progressFraction {
                // A route with no heights has no shape to draw its progress
                // on, and keeps the hairline: coverage while a walk is under
                // way, position otherwise.
                TrailWidgetProgressBar(fraction: fraction, tint: tint, onMap: hasMap)
            }
        }
        .shadow(color: .black.opacity(hasMap ? MapTextStyle.shadowOpacity : 0), radius: 2, y: 1)
    }

    /// What the widget's canvas holds under ``foreground``: the map with the
    /// trail on it, and the scrim over a rendered one.
    @ViewBuilder var backdrop: some View {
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
        // A rendered map frames the trail with room of its own. The line
        // drawn alone is fitted to whatever it is given, so it is given the
        // widget less its foot, and as much off its head to stay in the
        // middle: clear of the ribbon and the bottom line, and no further
        // under the top line than it was.
        .padding(.vertical, hasMap ? 0 : footHeight)

        if hasMap {
            GeometryReader { proxy in scrim(height: proxy.size.height) }
        }
    }

    /// Darkens only the two bands something is drawn in, so the middle of the
    /// map — where the trail is — keeps its own contrast.
    private func scrim(height: Double) -> some View {
        let bottom = Self.bottomScrim(foot: footHeight, hasWords: footer != nil, height: height)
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
