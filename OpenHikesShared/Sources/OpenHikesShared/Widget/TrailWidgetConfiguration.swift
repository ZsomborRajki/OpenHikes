//
//  TrailWidgetConfiguration.swift
//  OpenHikesShared
//
//  What a hiker can choose about a placed widget: the trail it shows, or
//  nothing, which follows the app's selection.
//
//  `nil` has to go on meaning that, because it is what every widget placed
//  before there was a choice decodes as.
//
//  It is in this package because the app reads it too, to learn which trails
//  are pinned (`SharedHikeCatalogPublisher`).
//

import AppIntents

/// Not `nonisolated`: `@Parameter` wraps a mutable stored property, and it
/// cannot be applied to one.
public struct TrailWidgetConfiguration: WidgetConfigurationIntent {
    public static let title: LocalizedStringResource = "Trail"
    // periphery:ignore - an optional `AppIntent` requirement, read through
    // the AppIntents metadata rather than by any call site.
    public static let description = IntentDescription(
        "Shows a trail you choose, or your selected trail, or a hike currently being recorded."
    )

    /// The trail this widget is pinned to, or `nil` to follow the app's
    /// selection.
    @Parameter(title: "Trail") public var hike: HikeEntity?

    public init() {
        // `nil`: follow the selection.
    }
}
