//
//  TrailWidgetRecordingContent.swift
//  OpenWidget
//
//  The Home Screen widget while a recording is in progress, which outranks
//  the selected trail — see the precedence rule on `TrailWidgetEntry.init`.
//  Nested in `TrailWidgetEntryView`, which chooses between this and
//  `TrailWidgetContent` in its `systemContent`, and in a file of its own
//  beside the trail half's, TrailWidgetTrailContent.swift.
//

import OpenHikesShared
import SwiftUI
import WidgetKit

extension TrailWidgetEntryView {
    /// A recording in progress: the trace over a plain fill, with the same
    /// top line a trail draws and its clock along the bottom.
    ///
    /// **No progress bar, because there is no progress to report.** A trail
    /// has a length to be a fraction of; a recording is a walk of unknown
    /// extent, and every bar that could be drawn for it would be inventing a
    /// denominator — an elapsed-time stripe measures against nothing, and a
    /// filled bar says "done" about a walk that is still happening. The line
    /// on the map is the honest picture of how far it has come, and the
    /// distance chip in the corner is the number.
    ///
    /// **The clock, because it is the one figure that can move.** The system
    /// ticks it between two redraws, so a widget redrawn every twenty minutes
    /// still shows a recording that is running — see `TrailWidgetFooter` —
    /// and says one to VoiceOver (`WidgetSpokenValue`).
    struct RecordingWidgetContent: View {
        let snapshot: SharedRecordingSnapshot
        let weather: SharedWeatherReading?
        let family: WidgetFamily

        /// The room the system keeps round the widget's content. The trace
        /// is drawn in the background, which reaches the widget's edges, so
        /// it is the one thing here that has to count the margin itself.
        @Environment(\.widgetContentMargins) private var margins

        private static let glyphSpacing: Double = 5

        private var layout: TrailWidgetLayout {
            TrailWidgetLayout(family: family)
        }

        private var metrics: [TrailWidgetMetric] {
            snapshot.metrics(limit: layout.metricLimit)
        }

        private var footer: TrailWidgetFooter {
            TrailWidgetFooter(recording: snapshot, shown: layout.metricLimit)
        }

        /// What is spoken after the trail's name: how the recording is going,
        /// then the conditions it is going in.
        ///
        /// ``SharedRecordingSnapshot/pointCountText`` rather than
        /// `statusText`, whose other half is the distance — which is a chip
        /// here now and would otherwise be read out twice.
        private var accessibilityValue: WidgetSpokenValue {
            TrailWidgetSpeech.spoken(
                status: snapshot.pointCountText,
                metrics: snapshot.metricsAccessibilityText(limit: layout.metricLimit),
                weather: weather,
                footer: footer
            )
        }

        /// The one thing the removed title row still had to say: whether fixes
        /// are still arriving. A different shape rather than only a different
        /// colour, so a paused recording reads as paused without the reader
        /// having to tell red from grey.
        ///
        /// It survives the status line it used to sit beside, and leads the
        /// top row instead. The words are gone from the widget but not from
        /// VoiceOver, which leads with the snapshot's `title`; this is the
        /// only thing left that says "paused" to someone looking at it.
        private var stateGlyph: some View {
            Image(systemName: snapshot.isCapturingFixes ? "circle.fill" : "pause.fill")
                .font(.caption2)
                .foregroundStyle(snapshot.isCapturingFixes ? Color.red : Color.secondary)
                .accessibilityHidden(true)
        }

        var body: some View {
            // Read as one thing: whether a recording is running, then how it
            // is going. The title is no longer drawn, but VoiceOver still
            // leads with it — it is the only place the paused state is put
            // into words. See
            // ``View/trailWidgetCanvas(padding:bottomPadding:label:value:background:)``.
            foreground
                .trailWidgetCanvas(
                    padding: layout.padding,
                    bottomPadding: layout.padding,
                    label: snapshot.title,
                    value: accessibilityValue
                ) {
                    backdrop
                }
        }

        /// What stands on the trace: the top line, and the clock's.
        var foreground: some View {
            VStack(alignment: .leading, spacing: 0) {
                TrailWidgetHeaderRow(metrics: metrics, onMap: false) {
                    HStack(spacing: Self.glyphSpacing) {
                        stateGlyph
                        if let weather {
                            TrailWidgetTemperature(text: weather.formatted(), onMap: false)
                        }
                    }
                }

                Spacer(minLength: 0)

                TrailWidgetFooterLine(footer: footer, onMap: false)
            }
        }

        /// Never a rendered basemap: the recording map is the raw trace over
        /// a plain fill, so the text above is on a light surface, takes the
        /// standard label colours, and needs no scrim — unlike a trail's.
        ///
        /// Where it began is marked. Where it ends is the hiker, who is
        /// marked already.
        var backdrop: some View {
            Self.trace(of: snapshot, layout: layout, margin: margins.bottom)
        }

        /// The trace, in a widget whose content the system holds `margin`
        /// in from its bottom edge: stopped above the clock's line, and
        /// with as much off its head to stay in the middle.
        static func trace(
            of snapshot: SharedRecordingSnapshot,
            layout: TrailWidgetLayout,
            margin: Double
        ) -> some View {
            TrailMapView(
                polyline: snapshot.polyline,
                basemaps: nil,
                tint: .red,
                pauseIndices: snapshot.pauseIndices ?? [],
                liveFix: snapshot.polyline.last,
                lineWidth: layout.routeLineWidth,
                ends: .start
            )
            .padding(.vertical, tracePadding(layout: layout, margin: margin))
        }

        /// How far up from the widget's bottom edge the clock's line
        /// reaches: the system's margin under the content, the widget's own
        /// padding, and the line. The margin is most of it on a Home
        /// Screen, where a trace that counted only the line ran under the
        /// clock.
        static func clockLineReach(padding: Double, margin: Double) -> Double {
            margin + padding + TrailWidgetLayout.footerHeight
        }

        /// What comes off the trace's foot to stop it above the clock's
        /// line: the line's reach, less the margin the trace keeps inside
        /// whatever room it is given, which would otherwise be counted
        /// twice and leave a small widget a trace a few points tall.
        static func tracePadding(layout: TrailWidgetLayout, margin: Double) -> Double {
            let kept = TrailMapView.plainLineMargin(lineWidth: layout.routeLineWidth)
            return max(0, clockLineReach(padding: layout.padding, margin: margin) - kept)
        }
    }
}
