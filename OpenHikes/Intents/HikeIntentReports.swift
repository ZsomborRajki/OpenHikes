//
//  HikeIntentReports.swift
//  OpenHikes
//
//  What an intent hands back, and the sentence Siri says out of it. `Sendable`
//  values, because the answer goes to a system process that cannot hold a
//  SwiftData row, and a suite can read the wording off them.
//

import Foundation
import OpenHikesData

/// What Core Location will do to a recording started right now, which decides
/// whether "start a hike" can be answered without the app on screen.
nonisolated enum HikeIntentAuthorization: Equatable, Sendable {
    case denied
    case granted
    /// Authorized at reduced accuracy, which meets a second prompt on both a
    /// start and a resume, as foreground-only as the first.
    case reducedAccuracy
    /// Nobody has been asked, and the prompt can only be shown in front.
    case undecided

    /// Whether starting or resuming from here would meet a prompt that only
    /// exists in the foreground.
    var needsForeground: Bool {
        switch self {
        case .reducedAccuracy, .undecided: true
        // Nothing on screen undoes a refusal, so bringing the app forward would
        // interrupt for nothing.
        case .denied, .granted: false
        }
    }
}

nonisolated struct LiveRecordingReport: Equatable, Sendable {
    let distance: Measurement<UnitLength>
    let elapsed: TimeInterval
    let isPaused: Bool
    /// The trail under the hiker, when the live matcher has one.
    let trailName: String?
    /// Whether newer fixes have overtaken the match behind ``trailName``
    /// (``RecordingStats/isCurrentTrailStale``), so that the sentence hedges as
    /// the recording screen does.
    let isTrailNameStale: Bool
    /// Which recording this is: ``HikeRecorder/sessionID``, new with every
    /// start, and `nil` until the recorder has made it. Never spoken. The
    /// watch's mirror keeps the last report it showed, and learns from this
    /// that another recording began between two that read the same.
    var sessionID: UUID?
}

/// A hike that is finished and saved.
nonisolated struct FinishedHikeReport: Equatable, Sendable {
    let id: UUID
    let title: String
    let date: Date
    let distance: Measurement<UnitLength>
    /// `nil` for a route with no clock (``Hike/durationSeconds``).
    let duration: TimeInterval?
}

/// What a Stop asked for by Siri, Control Center or the watch came to. A
/// recording with no line is ended, which is neither saved nor a failure to
/// save.
nonisolated enum StoppedRecordingReport: Equatable, Sendable {
    /// Too short to be a hike, with nothing of the hiker's on it. No draft is
    /// left behind.
    case endedEmpty
    case saved(FinishedHikeReport)
}

/// Everything walked in a day.
nonisolated struct HikeTotalsReport: Equatable, Sendable {
    let hikeCount: Int
    let distance: Measurement<UnitLength>
}

// MARK: - What gets said

nonisolated extension LiveRecordingReport {
    /// One sentence, spoken: `.wide`, because a speech synthesizer has to guess
    /// at "2.4 km". `usage: .road` keeps the region's own units.
    var spokenSummary: String {
        let length = distance.formatted(
            .measurement(width: .wide, usage: .road)
        )
        let clock = HikeFormat.spokenDuration(elapsed)
        let lead = isPaused
            ? String(localized: "Your hike is paused at \(length)")
            : String(localized: "You’re \(length) in")
        guard let trailName, !trailName.isEmpty else {
            return String(localized: "\(lead), \(clock) elapsed.")
        }
        // "last on" for a match that newer fixes have overtaken.
        return isTrailNameStale
            ? String(localized: "\(lead), last on \(trailName), \(clock) elapsed.")
            : String(localized: "\(lead) on \(trailName), \(clock) elapsed.")
    }
}

nonisolated extension FinishedHikeReport {
    var spokenSummary: String {
        let length = distance.formatted(
            .measurement(width: .wide, usage: .road)
        )
        let day = date.formatted(date: .abbreviated, time: .omitted)
        guard let duration else {
            return String(localized: "\(title): \(length) on \(day).")
        }
        return String(localized: "\(title): \(length) in \(HikeFormat.spokenDuration(duration)) on \(day).")
    }
}

nonisolated extension StoppedRecordingReport {
    /// What the hiker hears after Stop. "Saved" and not "Stopped", because what
    /// they want confirmed is that the hike survived.
    var spokenConfirmation: String {
        switch self {
        case .endedEmpty: String(localized: "Recording stopped. It was too short to save as a hike.")
        case .saved(let hike): String(localized: "Saved \(hike.spokenSummary)")
        }
    }
}

nonisolated extension HikeTotalsReport {
    /// The count as well as the distance, because no hikes and a hike of no
    /// length are different answers.
    func spokenSummary(for label: String) -> String {
        guard hikeCount > 0 else { return String(localized: "You haven’t recorded a hike \(label).") }
        let length = distance.formatted(
            .measurement(width: .wide, usage: .road)
        )
        let hikes = String(localized: "\(hikeCount) hikes")
        return String(localized: "\(length) across \(hikes) \(label).")
    }
}
