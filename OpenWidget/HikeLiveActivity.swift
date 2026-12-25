//
//  HikeLiveActivity.swift
//  OpenWidget
//
//  The Live Activity: one `ActivityConfiguration` for a recording and for a
//  followed trail. `HikeLiveActivityController` in the app decides when one
//  starts, updates and ends.
//
//  Everything drawn comes from `context.state`, and from `context.isStale`,
//  the system's word that no update has come in time. Nothing here reads the App
//  Group or asks for a location, so the panel holds while the app is suspended.
//
//  Pause and Resume are intents, and Stop is a link that opens the app with
//  Stop's question up (`HikeActivityControlIntents.swift`). A tap anywhere
//  else opens the recording, or the trail's own screen.
//

import ActivityKit
import OpenHikesShared
import SwiftUI
import WidgetKit

struct HikeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HikeActivityAttributes.self) { context in
            HikeActivityContentView(
                attributes: context.attributes,
                state: context.state,
                isStale: context.isStale
            )
            .activityBackgroundTint(nil)
            .activitySystemActionForegroundColor(
                Color(hex: context.attributes.tintHex)
            )
            .widgetURL(context.attributes.deepLink)
        } dynamicIsland: { context in
            dynamicIsland(for: context)
        }
        // The paired watch's Smart Stack. Without this family watchOS builds the
        // activity out of the compact island's two regions, which name no trail
        // and say nothing of what is left.
        .supplementalActivityFamilies([.small])
    }

    private func dynamicIsland(
        for context: ActivityViewContext<HikeActivityAttributes>
    ) -> DynamicIsland {
        let presentation = context.attributes.presentation(
            for: context.state,
            isStale: context.isStale,
            metricLimit: HikeActivityLayout.expandedMetricLimit
        )
        let tint = context.attributes.tint
        return DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                HikeActivityFigure(
                    value: Text(presentation.primaryValue),
                    caption: presentation.primaryCaption
                )
            }
            DynamicIslandExpandedRegion(.trailing) {
                expandedTrailing(presentation)
            }
            DynamicIslandExpandedRegion(.center) {
                expandedCenter(for: context)
            }
            DynamicIslandExpandedRegion(.bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    expandedBottom(presentation, tint: tint)
                    HikeActivityRefusal(
                        subject: context.attributes.subject,
                        state: context.state,
                        lineLimit: HikeActivityLayout.expandedRefusalLineLimit
                    )
                }
                .padding(.bottom, HikeActivityLayout.expandedBottomPadding)
            }
        } compactLeading: {
            Image(systemName: presentation.symbolName)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        } compactTrailing: {
            Text(presentation.primaryValue)
                .monospacedDigit()
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        } minimal: {
            Image(systemName: presentation.symbolName)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        }
        .widgetURL(context.attributes.deepLink)
        .keylineTint(tint)
    }

    /// The clock or the distance left, and nothing at all when there is neither.
    /// The frame goes on only with a figure, because the region collapses around
    /// an empty view and not around a framed one.
    @ViewBuilder
    private func expandedTrailing(
        _ presentation: HikeActivityPresentation
    ) -> some View {
        if presentation.secondary != nil {
            HikeActivitySecondaryFigure(presentation: presentation)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// The trail's name, its status, its progress and the chips.
    ///
    /// The one region that speaks: the expanded island is read as one element, so
    /// the label and the value are attached here.
    private func expandedBottom(
        _ presentation: HikeActivityPresentation,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HikeActivityHeader(presentation: presentation, tint: tint)
            if let progress = presentation.progress {
                TrailWidgetProgressBar(
                    fraction: progress,
                    tint: tint,
                    onMap: false
                )
            }
            HikeActivityMetricRow(metrics: presentation.metrics)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.accessibilityLabel)
        .accessibilityValue(presentation.accessibilityValue)
    }

    /// The pause, the resume and the Stop. Outside ``expandedBottom(_:tint:)``,
    /// because VoiceOver cannot press a button inside a combined element.
    private func expandedCenter(
        for context: ActivityViewContext<HikeActivityAttributes>
    ) -> some View {
        HikeActivityControls(
            subject: context.attributes.subject,
            state: context.state,
            tint: context.attributes.tint,
            saysRefusal: false
        )
    }
}
