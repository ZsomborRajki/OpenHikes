//
//  MovementReminder.swift
//  OpenHikes
//
//  What a reminder says, and the identifiers the system knows it by.
//
//  Never rename an identifier. A delivered banner carries its category and can
//  sit on the phone across an update, and a button that the new build does not
//  know does nothing.
//

import Foundation
#if canImport(UserNotifications)
import OpenHikesData
import UserNotifications
#endif

/// One of the things this app interrupts a walk to say. The identifier is the
/// kind's and not the post's, so that a second reminder of a kind replaces the
/// banner already on the Lock Screen.
nonisolated enum MovementReminderKind: String, CaseIterable, Sendable {
    /// At the walk's own pace, the followed trail ends after civil dusk: see
    /// ``DuskWatch``.
    case afterDark = "afterDark"
    /// The hiker is no longer on the route of the walk under way.
    case leftTheTrail = "leftTheTrail"
    /// Auto-Pause has held the recording paused for half an hour: the hike may
    /// be over, and the recording still uses location.
    case longAutoPause = "longAutoPause"
    /// The recording is running and the hiker has not moved in a while.
    case pauseRecording = "pauseRecording"
    /// The recording is paused and the hiker is plainly walking.
    case resumeRecording = "resumeRecording"
    /// The walk along a followed trail is paused, and the trail is being
    /// covered anyway.
    case resumeWalk = "resumeWalk"
    /// A severe-weather alert at the place the hiker is looking at. Decided by
    /// ``WeatherAlertWatch`` and not by ``MovementReminderController``, because
    /// the weather poll drives it.
    case severeWeather = "severeWeather"

    var notificationIdentifier: String { "openhikes.reminder.\(rawValue)" }
    var categoryIdentifier: String { "openhikes.category.\(rawValue)" }

    /// The button the banner offers, or `nil` where none would settle anything:
    /// one that only silenced a warning would offer to stop saying it, and Stop
    /// asks questions a banner cannot.
    var action: MovementReminderAction? {
        switch self {
        case .afterDark, .leftTheTrail, .longAutoPause, .severeWeather: nil
        case .pauseRecording: .pause
        case .resumeRecording, .resumeWalk: .resume
        }
    }

    #if canImport(UserNotifications)
    /// Whether the banner breaks through a Focus, which silences `.active` and
    /// is likely to be on during a walk. Only the warnings do: the rest are
    /// bookkeeping about a recording or a walk.
    ///
    /// `.timeSensitive` needs
    /// `com.apple.developer.usernotifications.time-sensitive` in
    /// `OpenHikes.entitlements`. A build without it delivers at `.active` with
    /// no error, and no test can tell: iOS has no `SecTask`, and the archive CI
    /// builds is unsigned.
    var interruptionLevel: UNNotificationInterruptionLevel {
        switch self {
        case .afterDark, .leftTheTrail, .severeWeather: .timeSensitive
        case .longAutoPause, .pauseRecording, .resumeRecording, .resumeWalk: .active
        }
    }
    #endif

    /// Where this sorts inside a Notification Summary. Left unset, a tie is
    /// ordered arbitrarily and could bury a storm warning. Every warning
    /// outranks the bookkeeping.
    var relevanceScore: Double {
        switch self {
        case .severeWeather: Relevance.weatherWarning
        case .leftTheTrail: Relevance.offTheRoute
        case .afterDark: Relevance.lightRunningOut
        case .resumeRecording, .resumeWalk: Relevance.walkGoingUnrecorded
        case .longAutoPause: Relevance.recordingLeftRunning
        case .pauseRecording: Relevance.stopCountedAsMoving
        }
    }

    private enum Relevance {
        /// An agency's warning, not this app's.
        static let weatherWarning = 1.0
        /// About the ground underfoot.
        static let offTheRoute = 0.8
        /// About the hours ahead.
        static let lightRunningOut = 0.7
        /// The kilometres lost cannot be recovered afterwards.
        static let walkGoingUnrecorded = 0.5
        /// Nothing of the walk is being lost, but the battery is being spent.
        static let recordingLeftRunning = 0.4
        /// Only the moving-time average is spoiled.
        static let stopCountedAsMoving = 0.3
    }
}

/// What a button on a reminder does. Both run in this app's process without
/// bringing it to the front. The raw values are identifiers too: see this
/// file's header.
nonisolated enum MovementReminderAction: String, CaseIterable, Sendable {
    case pause = "pause"
    case resume = "resume"

    var title: String {
        switch self {
        case .pause: String(localized: "Pause")
        case .resume: String(localized: "Resume")
        }
    }
}

nonisolated struct MovementReminder: Equatable, Sendable {
    let kind: MovementReminderKind
    let title: String
    let body: String
    /// How long after it is posted the banner is shown, or `nil` for at once.
    /// Only ``MovementReminderKind/longAutoPause`` waits: see
    /// ``MovementReminderController/recordingDidAutoPause(since:)``.
    var delay: TimeInterval?

    var notificationIdentifier: String { kind.notificationIdentifier }
    var categoryIdentifier: String { kind.categoryIdentifier }
}

/// The words. The app's own say what it noticed before what to do about it, and
/// claim nothing it has not measured.
nonisolated enum MovementReminderWording {
    /// In the reader's own units, at road precision.
    static func distance(_ meters: Double) -> String {
        guard meters.isFinite else { return "—" }
        return Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func resumeRecording(movedMeters: Double, pausedFor: TimeInterval) -> MovementReminder {
        MovementReminder(
            kind: .resumeRecording,
            title: String(localized: "Still hiking?"),
            body: String(
                localized: """
                    Your recording has been paused for \(HikeFormat.duration(pausedFor)) and you’ve moved \
                    \(distance(movedMeters)) since. Resume to put the rest of the hike on the track.
                    """
            )
        )
    }

    /// Named when there is a name, because a hiker who has been comparing
    /// trails cannot otherwise tell which walk this is.
    static func resumeWalk(trailTitle: String, movedMeters: Double) -> MovementReminder {
        let subject = trailTitle.isEmpty ? String(localized: "Your hike") : trailTitle
        return MovementReminder(
            kind: .resumeWalk,
            title: String(localized: "Still on the trail?"),
            body: String(
                localized: """
                    \(subject) is paused, but you’ve covered \(distance(movedMeters)) of it since. Resume \
                    to keep your progress.
                    """
            )
        )
    }

    /// No instruction in the body: the app cannot see the terrain.
    static func leftTheTrail(trailTitle: String, offRouteMeters: Double) -> MovementReminder {
        let subject = trailTitle.isEmpty ? String(localized: "the trail") : trailTitle
        return MovementReminder(
            kind: .leftTheTrail,
            title: String(localized: "Off the trail"),
            body: String(localized: "You’re about \(distance(offRouteMeters)) from \(subject).")
        )
    }

    /// No instruction: turning back or pushing on is the hiker's call.
    static func afterDark(trailTitle: String, finishAt: Date, civilDusk: Date) -> MovementReminder {
        let subject = trailTitle.isEmpty ? String(localized: "the trail") : trailTitle
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        return MovementReminder(
            kind: .afterDark,
            title: String(localized: "Finishing after dark"),
            body: String(
                localized: """
                    At your pace you’ll reach the end of \(subject) around \(finishAt.formatted(time)), and \
                    it’s dark from \(civilDusk.formatted(time)).
                    """
            )
        )
    }

    /// The authority's own headline, never reworded. The alert's link is not in
    /// the body, because a banner cannot make one tappable: tapping opens the
    /// app, whose sheet draws the link WeatherKit's terms require.
    static func severeWeather(
        _ alert: WeatherAlertSummary,
        placeName: String
    ) -> MovementReminder {
        let subject = placeName.isEmpty ? String(localized: "your route") : placeName
        return MovementReminder(
            kind: .severeWeather,
            title: String(localized: "Weather warning"),
            body: String(localized: "\(alert.summary) — \(subject). Issued by \(alert.source).")
        )
    }

    /// The duration is the policy's and not measured, because the banner is
    /// worded when the pause begins and shown when the half hour is up.
    static func longAutoPause(pausedFor: TimeInterval) -> MovementReminder {
        MovementReminder(
            kind: .longAutoPause,
            title: String(localized: "Finished your hike?"),
            body: String(
                localized: """
                    Your recording has been auto-paused for \(HikeFormat.duration(pausedFor)) and is still \
                    using location. If your hike is over, stop the recording.
                    """
            )
        )
    }

    static func pauseRecording(stillFor: TimeInterval) -> MovementReminder {
        MovementReminder(
            kind: .pauseRecording,
            title: String(localized: "Taking a break?"),
            body: String(
                localized: """
                    You haven’t moved for \(HikeFormat.duration(stillFor)). Pause the recording to keep the \
                    stop out of your moving time.
                    """
            )
        )
    }
}
