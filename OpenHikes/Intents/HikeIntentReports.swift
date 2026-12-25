//
//  HikeIntentReports.swift
//  OpenHikes
//
//  What an intent hands back, and the sentence Siri says out of it. `Sendable`
//  values, because the answer goes to a system process that cannot hold a
//  SwiftData row.
//

import Foundation
import OpenHikesData
import OpenHikesShared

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

/// What a Stop asked for by Siri, Control Center or the watch came to. A
/// recording with no line is ended, which is neither saved nor a failure to
/// save.
nonisolated enum StoppedRecordingReport: Equatable, Sendable {
    /// Too short to be a hike, with nothing of the hiker's on it. No draft is
    /// left behind.
    case endedEmpty
    case saved(SharedHikeSummary)
}

/// Everything walked in a day.
nonisolated struct HikeTotalsReport: Equatable, Sendable {
    let hikeCount: Int
    let distance: Measurement<UnitLength>
}

nonisolated extension SharedHikeSummary {
    /// `hike` under the name the hiker sees, for the catalogue, the watch, and
    /// what Siri says of it.
    ///
    /// Reads the clock the row stores, ``Hike/durationSeconds``, and never the
    /// route, which is external storage decoded whole. This runs for the whole
    /// library at launch, and on the main actor when an intent stops a recording.
    ///
    /// The column is written by the rule `HikeRouteStatistics` measures
    /// *Duration* by, so this is what the hike's own screen says.
    init(_ hike: Hike) {
        self.init(
            id: hike.id,
            name: hike.displayTitle,
            date: hike.date,
            distanceMeters: hike.distanceMeters,
            durationSeconds: hike.durationSeconds
        )
    }
}

// MARK: - What gets said

nonisolated extension LiveRecordingReport {
    /// One sentence, spoken: `.wide`, because a speech synthesizer has to guess
    /// at "2.4 km".
    var spokenSummary: String {
        let length = HikeFormat.spokenLength(distance.converted(to: .meters).value)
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

nonisolated extension SharedHikeSummary {
    var spokenSummary: String {
        let length = HikeFormat.spokenLength(distanceMeters)
        let day = date.formatted(date: .abbreviated, time: .omitted)
        guard let durationSeconds else {
            return String(localized: "\(name): \(length) on \(day).")
        }
        return String(localized: "\(name): \(length) in \(HikeFormat.spokenDuration(durationSeconds)) on \(day).")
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
        let length = HikeFormat.spokenLength(distance.converted(to: .meters).value)
        let hikes = String(localized: "\(hikeCount) hikes")
        return String(localized: "\(length) across \(hikes) \(label).")
    }
}
