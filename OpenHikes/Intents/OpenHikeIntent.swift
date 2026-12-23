//
//  OpenHikeIntent.swift
//  OpenHikes
//
//  Opens a saved hike, by sending a request through ``HikeOpenRequests``. The
//  view tree does the rest, by the path the widget's own link takes. That path
//  already opens the recording screen for a hike being recorded, so nothing
//  here asks about one.
//

import AppIntents
import Foundation
import OpenHikesShared

/// Not `nonisolated`, because `@Parameter` and `@Dependency` wrap mutable
/// stored properties, and it cannot be applied to one.
struct OpenHikeIntent: AppIntent, HikeOpeningIntent {
    static let title: LocalizedStringResource = "Open Hike"
    // periphery:ignore - an optional `AppIntent` requirement, read through
    // the AppIntents metadata rather than by any call site.
    static let description = IntentDescription(
        "Opens a saved hike in OpenHikes, with its route on the map.",
        categoryName: "Hikes"
    )
    static let openAppWhenRun = true

    @Parameter(title: "Hike") var hike: HikeEntity

    @Dependency var openRequests: HikeOpenRequests

    /// `async` with nothing awaited, because the hop onto the main actor, where
    /// ``HikeOpenRequests`` lives, is the suspension. It reports nothing: a hike
    /// deleted since the shortcut was built is ignored by `openHike(id:)`, as it
    /// is from the widget.
    @MainActor
    func perform() async -> some IntentResult { // swiftlint:disable:this async_without_await
        requests.open(hikeID: hike.id)
        return .result()
    }
}
