//
//  TrailStatsWidget.swift
//  OpenWidget
//
//  The widget that leads with the figures, with the map in a panel beside them.
//  Medium and large only: the small size and the Lock Screen are the Trail
//  widget's.
//
//  **One provider, one entry and one configuration for both widgets.** So which
//  subject this shows, what a pin means and a recording's location sample are
//  settled where the Trail widget's are, and nothing here settles them again.
//
//  **Content margins are off**, because the map panel runs to the widget's edge.
//  The figures put the system's margins back themselves (`TrailStatsContent`).
//

import OpenHikesShared
import SwiftUI
import WidgetKit

struct TrailStatsWidget: Widget {
    /// The sizes this widget offers.
    static let supportedFamilies: [WidgetFamily] = [.systemMedium, .systemLarge]

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: TrailWidgetKind.statsID,
            intent: TrailWidgetConfiguration.self,
            provider: TrailWidgetProvider(gallery: .walk)
        ) { entry in
            TrailStatsEntryView(entry: entry)
        }
        .configurationDisplayName("Trail Stats")
        .description("Shows the figures of your selected trail, or of a hike being recorded, beside its map.")
        .supportedFamilies(Self.supportedFamilies)
        .contentMarginsDisabled()
    }
}

struct TrailStatsEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TrailWidgetEntry

    var body: some View {
        content
            .widgetURL(entry.deepLinkURL)
    }

    /// The Trail widget's three states, in its order. Each branch declares a
    /// container background, for the reason `TrailWidgetEntryView` gives.
    @ViewBuilder private var content: some View {
        if let recording = entry.recordingSnapshot {
            TrailStatsContent(
                presentation: TrailStatsPresentation(recording: recording),
                map: TrailStatsMap(recording: recording),
                weather: entry.weather,
                family: family
            )
        } else if let snapshot = entry.snapshot {
            TrailStatsContent(
                presentation: TrailStatsPresentation(trail: snapshot, now: entry.date),
                map: TrailStatsMap(trail: snapshot, basemaps: entry.basemaps),
                weather: entry.weather,
                family: family
            )
        } else {
            TrailWidgetEmptyState(isPinned: entry.isPinned)
        }
    }
}

/// What the map panel draws: a trail on its rendered map, or a recording's
/// trace on a plain fill.
struct TrailStatsMap {
    let polyline: [SharedTrailSnapshot.CodableCoordinate]
    let pauseIndices: [Int]
    let liveFix: SharedTrailSnapshot.CodableCoordinate?
    let basemaps: TrailBasemapSet?
    let tint: Color

    init(trail snapshot: SharedTrailSnapshot, basemaps: TrailBasemapSet?) {
        polyline = snapshot.polyline
        pauseIndices = snapshot.pauseIndices
        liveFix = snapshot.liveFix?.coordinate
        self.basemaps = basemaps
        tint = snapshot.tint
    }

    /// Never a rendered map: a recording's trace moves, and a map is rendered for
    /// a line that stays where it is.
    init(recording snapshot: SharedRecordingSnapshot) {
        polyline = snapshot.polyline
        pauseIndices = snapshot.pauseIndices ?? []
        liveFix = snapshot.polyline.last
        basemaps = nil
        tint = .red
    }

    /// The rendered maps a panel of `size` draws on, or `nil` where none of them
    /// shows the whole line there, and the panel draws the line alone.
    ///
    /// The panel is the shape `TrailBasemapVariant.tall` is rendered at. A set can
    /// lack that shape, where a render was left short or an earlier build made it,
    /// and the square or the wide map cropped to the panel would lose a trail's
    /// ends.
    func basemaps(in size: CGSize, appearance: TrailBasemapAppearance) -> TrailBasemapSet? {
        guard polyline.count > 1, let basemaps,
              basemaps.image(showingAll: polyline, in: size, appearance: appearance) != nil else { return nil }
        return basemaps
    }
}

/// Where the map panel stands, worked out from the widget's size so that the
/// figures and the background, which are laid out apart, agree on it.
///
/// The panel is the trailing three tenths of the widget. In the medium size
/// it runs the widget's whole height, which makes it very nearly the shape
/// `TrailBasemapVariant.tall` is rendered at. The large size keeps it that
/// shape, in the top trailing corner, so one rendered map serves both.
struct TrailStatsLayout: Equatable {
    /// The panel's share of the widget's width.
    static let panelWidthFraction: Double = 0.3
    /// The most of a large widget's height the panel may take.
    static let largestPanelHeightFraction: Double = 0.5

    let panel: CGSize
    let isLarge: Bool

    init(family: WidgetFamily, size: CGSize) {
        let width = (size.width * Self.panelWidthFraction).rounded()
        isLarge = family == .systemLarge
        let height = isLarge
            ? min(
                (width / TrailBasemapVariant.tall.aspectRatio).rounded(),
                size.height * Self.largestPanelHeightFraction
            )
            : size.height
        panel = CGSize(width: max(0, width), height: max(0, height))
    }
}

#Preview(as: .systemMedium) {
    TrailStatsWidget()
} timeline: {
    TrailWidgetProvider.walkedPlaceholderEntry()
    TrailWidgetProvider.placeholderEntry()
    TrailWidgetEntry(
        date: .now,
        snapshot: nil,
        recordingSnapshot: SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: .now.addingTimeInterval(-1800),
            distanceMeters: 2420,
            pointCount: 312,
            polyline: TrailWidgetProvider.placeholderSnapshot.polyline,
            elevationGainMeters: 180,
            averageSpeedMetersPerSecond: 1.4,
            elapsedSeconds: 1740
        )
    )
}

#Preview(as: .systemLarge) {
    TrailStatsWidget()
} timeline: {
    TrailWidgetProvider.walkedPlaceholderEntry()
    TrailWidgetProvider.placeholderEntry()
}
