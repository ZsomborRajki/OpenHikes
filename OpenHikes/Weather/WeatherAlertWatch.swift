//
//  WeatherAlertWatch.swift
//  OpenHikes
//
//  Which severe-weather alerts interrupt a walk, and which have been said.
//
//  **Once per alert, and not once per poll.** A storm warning stands for hours
//  and comes back with every reading.
//
//  An alert below the threshold, or over somewhere the hiker is not, is only
//  drawn in the sheet. One that ``WeatherAlertSession`` does not cover is not
//  marked as said either: it is still news when the walk there starts.
//

import Foundation

nonisolated enum WeatherAlertPolicy {
    /// The least severe grade worth a banner. A moderate alert is weather a
    /// hiker dressed for.
    static let interruptionThreshold: WeatherAlertSeverity = .severe

    /// How many alerts are remembered as said, so that the set cannot grow for
    /// ever. Well above what can stand over one place at once, because an
    /// alert forgotten while it stands is said again.
    static let rememberedAlertLimit = 64
}

/// The alerts said about one subject.
nonisolated struct WeatherAlertWatch: Equatable {
    /// The alerts already said, oldest first for the limit to drop.
    private var announced: [Mark] = []

    /// One alert marked said, and by which pass (``retract(markedBy:)``).
    nonisolated private struct Mark: Equatable {
        let alertID: String
        let pass: UUID
    }

    init() {
        // Nothing said yet.
    }

    /// Marks what `alerts` has that is worth saying, and returns it, worst
    /// first.
    ///
    /// Neither ``WeatherAlerts/unavailable`` nor ``WeatherAlerts/clear``
    /// forgets what was said: the first says nothing about the storm, and
    /// after the second the same warning issued again is not worth a second
    /// banner.
    ///
    /// A caller that may yet fail to post asks ``unannounced(in:)`` first. An
    /// alert marked behind a refused permission prompt would stay silent after
    /// the hiker allowed notifications.
    ///
    /// `pass` names the attempt, for a caller that may have to take its marks
    /// back.
    mutating func observed(
        _ alerts: WeatherAlerts,
        by pass: UUID = UUID()
    ) -> [WeatherAlertSummary] {
        let worthSaying = unannounced(in: alerts)

        for alert in worthSaying {
            announced.append(Mark(alertID: alert.id, pass: pass))
        }
        if announced.count > WeatherAlertPolicy.rememberedAlertLimit {
            announced.removeFirst(announced.count - WeatherAlertPolicy.rememberedAlertLimit)
        }
        return worthSaying
    }

    /// Takes back what ``observed(_:by:)`` marked for `pass`, for a banner the
    /// system refused, so that the next reading says it again.
    ///
    /// Only that pass's marks, never the alerts by identifier: a refusal can
    /// come late, after another pass has said the same alert in a banner that
    /// went up.
    mutating func retract(markedBy pass: UUID) {
        announced.removeAll { $0.pass == pass }
    }

    /// What ``observed(_:by:)`` would answer, without marking any of it.
    func unannounced(in alerts: WeatherAlerts) -> [WeatherAlertSummary] {
        WeatherAlertSummary.worstFirst(
            alerts.summaries
                .filter { $0.severity >= WeatherAlertPolicy.interruptionThreshold }
                .filter { alert in !announced.contains { $0.alertID == alert.id } }
        )
    }
}

/// What the hiker is doing, which decides whether an alert is theirs to hear.
/// The app knows they are out in the weather only while a walk or a recording
/// runs. Otherwise the badge is about a place being looked at.
nonisolated enum WeatherAlertSession: Equatable, Sendable {
    case browsing
    /// A recording is under way, which pins the badge to the hiker
    /// (``WeatherFocus/pinToHiker(at:)``).
    case recording
    case walking(hikeID: UUID)

    /// Whether `subject` is where this hiker is: `me` while a walk or a
    /// recording runs, and the walked trail on a walk, but no other trail and
    /// no searched place.
    ///
    /// A recording covers `me` alone. Anything else is a reading for the place
    /// the hiker was looking at just before the pin.
    func covers(_ subject: WeatherSubject) -> Bool {
        switch (self, subject) {
        case (.browsing, _):
            false
        case (.recording, .me), (.walking, .me):
            true
        case let (.walking(walked), .trail(_, hikeID, _)):
            walked == hikeID
        case (.recording, _), (.walking, .place):
            false
        }
    }
}
