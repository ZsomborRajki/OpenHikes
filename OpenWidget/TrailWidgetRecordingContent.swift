//
//  TrailWidgetRecordingContent.swift
//  OpenWidget
//
//  The Home Screen widget while a recording is in progress, which outranks
//  the selected trail — see the precedence rule on `TrailWidgetEntry.init`.
//  Nested in `TrailWidgetEntryView`, which chooses between this and
//  `TrailWidgetContent` in one `switch`, and in a file of its own beside the
//  trail half's, TrailWidgetTrailContent.swift.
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
    /// still shows a recording that is running — see `TrailWidgetFooter`.
    struct RecordingWidgetContent: View {
        let snapshot: SharedRecordingSnapshot
        let weather: SharedWeatherReading?
        let family: WidgetFamily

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
        private var accessibilityValue: String {
            TrailWidgetSpeech.value(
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
        /// VoiceOver, which still speaks `statusText`; this is the only thing
        /// left that says "paused" to someone looking at it.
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
            // into words. See ``View/trailWidgetCanvas(padding:label:value:background:)``.
            foreground
                .trailWidgetCanvas(
                    padding: layout.padding,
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
        /// marked already. The trace is fitted to the widget less the
        /// clock's line, and as much off its head to stay in the middle, so
        /// it does not run under the clock.
        var backdrop: some View {
            TrailMapView(
                polyline: snapshot.polyline,
                basemaps: nil,
                tint: .red,
                liveFix: snapshot.polyline.last,
                lineWidth: layout.routeLineWidth,
                ends: .start
            )
            .padding(.vertical, TrailWidgetLayout.footerHeight)
        }
    }
}
