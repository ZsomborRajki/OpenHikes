//
//  TrailWidgetRecordingContent.swift
//  OpenWidget
//
//  The Home Screen widget while a recording is in progress, which outranks the
//  selected trail (`TrailWidgetEntry.init`).
//

import OpenHikesShared
import SwiftUI
import WidgetKit

extension TrailWidgetEntryView {
    /// A recording in progress: the trace over a plain fill, with the same top line
    /// a trail draws and its clock along the bottom.
    ///
    /// **No progress bar**, because nothing knows how long the walk will be.
    ///
    /// **The clock, because it is the one figure that can move** between two
    /// redraws, which are twenty minutes apart (`TrailWidgetFooter`).
    struct RecordingWidgetContent: View {
        let snapshot: SharedRecordingSnapshot
        let weather: SharedWeatherReading?
        let family: WidgetFamily

        /// The trace is drawn in the background, which reaches the widget's edges,
        /// so it has to count the system's margin itself.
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

        /// ``SharedRecordingSnapshot/pointCountText`` and not `statusText`, for the
        /// reason ``TrailWidgetSpeech`` gives.
        private var accessibilityValue: WidgetSpokenValue {
            TrailWidgetSpeech.spoken(
                status: snapshot.pointCountText,
                metrics: TrailWidgetMetric.accessibilityText(for: metrics),
                weather: weather,
                footer: footer
            )
        }

        /// Whether fixes are still arriving, and the only thing drawn that says
        /// "paused". By shape as well as by color, so that nobody has to tell red
        /// from gray.
        private var stateGlyph: some View {
            Image(systemName: snapshot.isCapturingFixes ? "circle.fill" : "pause.fill")
                .font(.caption2)
                .foregroundStyle(snapshot.isCapturingFixes ? Color.red : Color.secondary)
                .accessibilityHidden(true)
        }

        var body: some View {
            // The title is spoken and never drawn. It is the only place the paused
            // state is put into words.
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

        /// Never a rendered basemap, so the text above takes the standard label
        /// colors and needs no scrim. Where the trace ends is the hiker, who is
        /// marked already.
        var backdrop: some View {
            Self.trace(of: snapshot, layout: layout, margin: margins.bottom)
        }

        /// The trace, in a widget whose content the system holds `margin` in from its
        /// bottom edge: stopped above the clock's line, and with as much off its head
        /// to stay in the middle.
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

        /// How far up from the widget's bottom edge the clock's line reaches. The
        /// system's margin is most of it on a Home Screen, and a trace that does not
        /// count it runs under the clock.
        static func clockLineReach(padding: Double, margin: Double) -> Double {
            margin + padding + TrailWidgetLayout.footerHeight
        }

        /// What comes off the trace's foot to stop it above the clock's line: the
        /// line's reach, less the margin the trace keeps inside whatever room it is
        /// given. Counted twice, that margin leaves a small widget a trace a few
        /// points tall.
        static func tracePadding(layout: TrailWidgetLayout, margin: Double) -> Double {
            let kept = TrailMapView.plainLineMargin(lineWidth: layout.routeLineWidth)
            return max(0, clockLineReach(padding: layout.padding, margin: margin) - kept)
        }
    }
}
