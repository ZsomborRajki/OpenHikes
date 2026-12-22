//
//  TrailStatsWidget.swift
//  OpenWidget
//
//  The widget that leads with the figures. The Trail widget is a map with
//  three chips on it; this one turns that round, for a hiker who wants to
//  read how long is left more than to look at where the trail goes. The
//  figures have the leading two thirds and the map a panel beside them.
//
//  **Medium and large only.** A small widget has no room for a column of
//  figures and a map, and the Trail widget already is the small answer. The
//  Lock Screen families are its as well.
//
//  **One provider and one entry for both widgets.** This one reads the store
//  through `TrailWidgetProvider` and draws a `TrailWidgetEntry`, so which
//  subject it shows is decided where the Trail widget's is: a recording
//  outranks the trail (`TrailWidgetEntry.init`), a pin holds a widget to its
//  trail, and a recording's location sample is taken once for both, by the
//  one sampler behind the one claim. Nothing here settles any of that again.
//  The configuration is the Trail widget's too, so a trail pinned here is a
//  pin the app already keeps a snapshot and a map for.
//
//  **Content margins are off**, because the map panel runs to the widget's
//  edge. The figures put the system's margins back themselves; see
//  `TrailStatsContent`.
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
            // One tap target, as on the Trail widget: the live recording, or
            // this trail's own screen.
            .widgetURL(entry.deepLinkURL)
    }

    /// The Trail widget's three states, in its order. Each branch declares a
    /// container background of its own, for the reason given there.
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
            TrailWidgetEmptyState()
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
        tint = Color(hex: snapshot.tintHex) ?? .green
    }

    /// Never a rendered map, as on the Trail widget: a recording's trace
    /// moves, and a map is rendered for a line that stays where it is.
    init(recording snapshot: SharedRecordingSnapshot) {
        polyline = snapshot.polyline
        pauseIndices = snapshot.pauseIndices ?? []
        liveFix = snapshot.polyline.last
        basemaps = nil
        tint = .red
    }

    /// The rendered maps a panel of `size` draws on, or `nil` where none of
    /// them shows the whole line there, and the panel draws the line alone,
    /// fitted to it.
    ///
    /// The panel is the shape `TrailBasemapVariant.tall` is rendered at, and
    /// a set can be without that shape: one rendered before it existed,
    /// until the app next refreshes it, or one a render left short. The
    /// square or the wide map would then be cropped to the panel, and the
    /// crop takes a trail's ends with it.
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
