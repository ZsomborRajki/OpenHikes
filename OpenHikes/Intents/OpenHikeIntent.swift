//
//  OpenHikeIntent.swift
//  OpenHikes
//
//  Spotlight fills in an OpenIntent's target with the indexed hike. The
//  coordinator hands its id to HikeOpenRequests, which can wait for a scene
//  and uses the widget's route for a deleted hike or a recording.
//

import AppIntents
import Foundation
import OpenHikesShared

/// Not `nonisolated`, because `@Parameter` and `@Dependency` wrap mutable
/// stored properties, and it cannot be applied to one.
struct OpenSavedHikeIntent: OpenIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Open Hike"
    // periphery:ignore - optional AppIntent metadata.
    static let description = IntentDescription(
        "Opens a saved hike in OpenHikes, with its route on the map.",
        categoryName: "Hikes"
    )

    @Parameter(title: "Hike") var target: HikeEntity
    @Dependency var appCoordinator: HikeIntentCoordinator

    @MainActor
    func perform() async -> some IntentResult { // swiftlint:disable:this async_without_await
        coordinator.openHike(withID: target.id)
        return .result()
    }
}

/// Saved shortcuts identify both `OpenHikeIntent` and its `hike` parameter by
/// name. Spotlight requires a wrapped `target`, so a computed alias cannot
/// serve both.
struct OpenHikeIntent: DeprecatedAppIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Open Hike"
    static let openAppWhenRun = true
    static var deprecation: IntentDeprecation<OpenSavedHikeIntent> {
        IntentDeprecation(replacedBy: OpenSavedHikeIntent.self)
    }

    @Parameter(title: "Hike") var hike: HikeEntity
    @Dependency var appCoordinator: HikeIntentCoordinator

    @MainActor
    func perform() async -> some IntentResult { // swiftlint:disable:this async_without_await
        coordinator.openHike(withID: hike.id)
        return .result()
    }
}
