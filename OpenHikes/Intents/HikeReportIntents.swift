//
//  HikeReportIntents.swift
//  OpenHikes
//
//  The questions worth asking a phone you are not looking at. Each is answered
//  with one sentence, in the background.
//

import AppIntents
import Foundation
import OpenHikesShared

struct CurrentHikeProgressIntent: AppIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Current Hike Progress"
    static let description = IntentDescription(
        "Says how far and how long you are into the hike you are recording.",
        categoryName: LocalizedStringResource("intent.category.recording", defaultValue: "Recording")
    )
    @available(iOS 26.0, *) static let supportedModes: IntentModes = .background

    @Dependency var appCoordinator: HikeIntentCoordinator

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let recording = try await coordinator.currentRecording()
        return .result(dialog: IntentDialog("\(recording.spokenSummary)"))
    }
}

struct HikeDistanceTodayIntent: AppIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Distance Hiked Today"
    // periphery:ignore - an optional `AppIntent` requirement, read through the
    // AppIntents metadata rather than by any call site.
    static let description = IntentDescription(
        "Adds up everything you have hiked today.",
        categoryName: "Hikes"
    )
    @available(iOS 26.0, *) static let supportedModes: IntentModes = .background

    /// What the totals are read back against. The coordinator resolves the day,
    /// so this string and that fetch have to go on meaning the same.
    private static let dayLabel = String(localized: "today")

    @Dependency var appCoordinator: HikeIntentCoordinator

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let totals = try await coordinator.totalsForToday()
        return .result(
            dialog: IntentDialog("\(totals.spokenSummary(for: Self.dayLabel))")
        )
    }
}

struct LastHikeIntent: AppIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Last Hike"
    // periphery:ignore - see `HikeDistanceTodayIntent.description`.
    static let description = IntentDescription(
        "Reports the most recent hike you finished.",
        categoryName: "Hikes"
    )
    @available(iOS 26.0, *) static let supportedModes: IntentModes = .background

    @Dependency var appCoordinator: HikeIntentCoordinator

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let hike = try await coordinator.lastOuting()
        // Returned as well as spoken, so that a Shortcut can carry it on.
        return .result(
            value: hike.spokenSummary,
            dialog: IntentDialog("\(hike.spokenSummary)")
        )
    }
}

/// How far and how long a *named* hike was. Its clock is the row's stored
/// ``Hike/durationSeconds``: an intent has a budget, and `HikeRouteStatistics`
/// walks every point.
struct HikeDurationIntent: AppIntent, HikeCoordinatingIntent {
    static let title: LocalizedStringResource = "Hike Summary"
    // periphery:ignore - see `HikeDistanceTodayIntent.description`.
    static let description = IntentDescription(
        "Reports how far and how long a hike you have saved was.",
        categoryName: "Hikes"
    )
    @available(iOS 26.0, *) static let supportedModes: IntentModes = .background

    @Parameter(title: "Hike") var hike: HikeEntity

    @Dependency var appCoordinator: HikeIntentCoordinator

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        // Read again and not taken off the parameter, because an entity can
        // outlive the hike it names.
        let report = try await coordinator.finishedHike(withID: hike.id)
        return .result(
            value: report.spokenSummary,
            dialog: IntentDialog("\(report.spokenSummary)")
        )
    }
}
