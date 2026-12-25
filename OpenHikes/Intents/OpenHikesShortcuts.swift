//
//  OpenHikesShortcuts.swift
//  OpenHikes
//
//  What Siri and Spotlight offer without the hiker building a shortcut first.
//
//  Every phrase has to carry `\(.applicationName)`, or it is never matched. The
//  build refuses one without it in `AppShortcuts.xcstrings`, and says nothing
//  of one that is only here.
//
//  **All ten shortcuts the system allows are taken.** It drops any after the
//  tenth in silence, so a new one takes another's place.
//  `OpenHikesShortcutsTests` refuses an eleventh.
//

import AppIntents

nonisolated struct OpenHikesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartHikeRecordingIntent(),
            phrases: [
                "Start a hike in \(.applicationName)",
                "Start recording a hike in \(.applicationName)",
                "Record a hike with \(.applicationName)",
            ],
            shortTitle: "Start Hike",
            systemImageName: "figure.hiking"
        )
        AppShortcut(
            intent: PauseHikeRecordingIntent(),
            phrases: [
                "Pause my hike in \(.applicationName)",
                "Pause my \(.applicationName) recording",
            ],
            shortTitle: "Pause Hike",
            systemImageName: "pause.circle"
        )
        AppShortcut(
            intent: ResumeHikeRecordingIntent(),
            phrases: [
                "Resume my hike in \(.applicationName)",
                "Resume my \(.applicationName) recording",
            ],
            shortTitle: "Resume Hike",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: StopHikeRecordingIntent(),
            phrases: [
                "Stop my hike in \(.applicationName)",
                "Finish my hike in \(.applicationName)",
                "Save my hike in \(.applicationName)",
            ],
            shortTitle: "Stop Hike",
            systemImageName: "stop.circle"
        )
        AppShortcut(
            intent: CurrentHikeProgressIntent(),
            phrases: [
                "How far have I hiked in \(.applicationName)",
                "How is my \(.applicationName) hike going",
            ],
            shortTitle: "Hike Progress",
            systemImageName: "location.north.line"
        )
        AppShortcut(
            intent: HikeDistanceTodayIntent(),
            phrases: [
                "How far did I hike today in \(.applicationName)",
                "My \(.applicationName) distance today",
            ],
            shortTitle: "Distance Today",
            systemImageName: "sum"
        )
        AppShortcut(
            intent: HikeDurationIntent(),
            phrases: [
                "How long was my hike in \(.applicationName)",
                "How far was my hike in \(.applicationName)",
                "Summarize a hike in \(.applicationName)",
            ],
            shortTitle: "Hike Summary",
            systemImageName: "figure.hiking.circle"
        )
        AppShortcut(
            intent: RecordAlongTrailIntent(),
            phrases: [
                "Record along a trail in \(.applicationName)",
                "Start recording along \(\.$hike) in \(.applicationName)",
                "Hike \(\.$hike) with \(.applicationName)",
            ],
            shortTitle: "Record Along Trail",
            systemImageName: "point.topleft.down.curvedto.point.bottomright.up"
        )
        AppShortcut(
            intent: OpenSavedHikeIntent(),
            phrases: [
                // Both forms, because a phrase with `\(\.$target)` matches only when
                // the hike is said in that place, and one without opens the
                // picker.
                "Open a hike in \(.applicationName)",
                "Show a hike in \(.applicationName)",
                "Open \(\.$target) in \(.applicationName)",
                "Show me \(\.$target) in \(.applicationName)",
            ],
            shortTitle: "Open Hike",
            systemImageName: "map"
        )
        AppShortcut(
            intent: LastHikeIntent(),
            phrases: [
                "What was my last hike in \(.applicationName)",
                "Show my last hike in \(.applicationName)",
            ],
            shortTitle: "Last Hike",
            systemImageName: "clock.arrow.circlepath"
        )
    }
}
