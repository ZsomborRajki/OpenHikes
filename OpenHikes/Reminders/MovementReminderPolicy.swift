//
//  MovementReminderPolicy.swift
//  OpenHikes
//
//  When a paused walk has stopped looking like a pause, and when a running
//  recording has stopped looking like walking.
//
//  A departure is measured from where the pause began, by two rules:
//
//  - Distance: how far away the hiker is, not how far they have walked. An
//    accumulated total adds up every GPS wobble as well, so a phone left on a
//    table walks half a kilometre in an hour.
//  - Pace: how much of that came inside one short window, so that somebody who
//    sets off on a bicycle hears about it within minutes.
//
//  The thresholds are on the cautious side. A missed reminder costs a kilometre
//  of track, and a spurious one costs the hiker's trust in the next.
//

import Foundation
import OpenHikesData

/// The thresholds every reminder in this folder is decided by.
nonisolated enum MovementReminderPolicy {
    /// How far from where the pause began is no longer a pause. Past a wander,
    /// such as a trip to a restaurant's toilets, and past any plausible fix
    /// error (``RecordingEnergyProfile/pausedWatch`` is a hundred-metre
    /// configuration), and about ten minutes at hiking pace.
    static let awayMeters = 500.0

    /// A shade over 2 m/s, which is a bicycle, a jog or a bus and well above a
    /// stroll. It shortens the wait for a reminder, and still asks for real
    /// ground covered.
    static let paceMeters = 250.0
    static let paceWindow: TimeInterval = 120

    /// Both bounds apply: another reminder needs another ``awayMeters`` and
    /// another quarter of an hour. A fourth banner would reach the hiker no
    /// better than the third.
    static let quietFor: TimeInterval = 15 * 60
    static let maximumReminders = 3

    /// How long a running recording sees no movement before the app suggests
    /// pausing it. Longer than most stops, which want no notification.
    static let stillFor: TimeInterval = 15 * 60

    /// How long an auto-pause lasts before the hiker is asked whether the hike
    /// is over. Twice ``stillFor``, because the stop is already out of every
    /// figure: what is left to catch is a recording forgotten after the walk,
    /// still spending location.
    static let autoPausedFor: TimeInterval = 30 * 60

    /// How far off the line counts as having left the trail, for telling the
    /// hiker.
    ///
    /// Past what the terrain explains: a switchback's legs are 20–60 m apart, a
    /// forest road can run within a hundred metres of the path, and a fix under
    /// trees or against a rock face is routinely off by fifty. Wider than
    /// `BackgroundTrailTracker`'s `offRouteExitMeters`, where being wrong costs
    /// only a word on a Lock Screen.
    static let offTrailMeters = 150.0

    /// How long that has to hold. A single far fix is as likely a bad fix as a
    /// wrong turn, and two minutes down the wrong path can still be walked
    /// back.
    static let offTrailDwell: TimeInterval = 120

    /// How far back onto the line counts as having rejoined it, which re-arms
    /// the reminder. Between the two thresholds the hiker is neither told again
    /// nor considered to have returned.
    static let onTrailAgainMeters = RouteProfile.followMatchThresholdMeters

    /// The loosest fix a displacement is measured with: looser than the paused
    /// watch asks for, and still able to tell ``awayMeters`` from standing
    /// still.
    static let maximumFixAccuracy = 200.0
}

/// One paused subject's movement since it was paused, fed a distance from the
/// anchor and not a position, so that a recording and a followed trail share
/// one state machine.
///
/// Earning a reminder and spending one are two steps, because permission stands
/// between them: ``observe(awayMeters:at:)`` says when to try, and only
/// ``spendReminder(at:)`` counts anything. A refused attempt leaves the
/// allowance, which is for reminders the hiker could have heard, and the
/// baseline, because the ground since is still unreported. The quiet period
/// runs all the same, or every fix after the refusal would ask again.
///
/// ``PausedMovement`` is what waits for the answer.
nonisolated struct MovementWatch: Equatable, Sendable {
    private struct Sample: Equatable, Sendable {
        let awayMeters: Double
        let at: Date
    }

    /// Where the distance rule measures from: the anchor, and then wherever the
    /// hiker was at the last reminder.
    private var baselineMeters = 0.0
    /// The readings still inside the pace window.
    private var samples: [Sample] = []
    /// The newest reading taken. A reading carries its fix's own time, and
    /// fixes arrive out of order: significant-change delivery batches, and
    /// often begins with a cached one. An older reading is dropped.
    private(set) var lastObservedAt: Date?
    private(set) var remindersSent = 0
    /// The last attempt, whatever became of it, or the reminder itself if that
    /// went out later.
    private var quietSince: Date?
    /// How far from the anchor the hiker is now, while that has earned a
    /// reminder nobody has heard.
    private(set) var owedMeters: Double?
    /// Whether this pause has already said everything it is allowed to say.
    var isSpent: Bool {
        remindersSent >= MovementReminderPolicy.maximumReminders
    }

    /// Records how far from the anchor the hiker was at `date`.
    ///
    /// - Parameter date: when the reading was taken, not when it arrived, so
    ///   that a batch handed over together does not read as a burst.
    /// - Returns: whether to try reminding them now. What earned it stands in
    ///   ``owedMeters`` until it is spent, or until a reading earns nothing.
    mutating func observe(awayMeters: Double, at date: Date) -> Bool {
        if let lastObservedAt, date <= lastObservedAt { return false }
        lastObservedAt = date
        samples.removeAll { sample in
            date.timeIntervalSince(sample.at) > MovementReminderPolicy.paceWindow
        }
        // Read before the new reading joins them, or the burst would be
        // measured against itself.
        let oldest = samples.first
        samples.append(Sample(awayMeters: awayMeters, at: date))
        let traveled = awayMeters - baselineMeters
        let burst = oldest.map { awayMeters - $0.awayMeters } ?? 0
        guard !isSpent,
              traveled >= MovementReminderPolicy.awayMeters
                || burst >= MovementReminderPolicy.paceMeters else {
            owedMeters = nil
            return false
        }
        if let quietSince,
           date.timeIntervalSince(quietSince) < MovementReminderPolicy.quietFor {
            // Only a reminder already waiting moves with the hiker: after one
            // that went out, nothing is owed.
            if owedMeters != nil { owedMeters = awayMeters }
            return false
        }
        quietSince = date
        owedMeters = awayMeters
        return true
    }

    /// Spends the allowance on the reminder that is owed, if one still is.
    ///
    /// - Parameter date: when it is going out, which can be long after the fix
    ///   that earned it. The quiet period separates banners, not fixes.
    /// - Returns: how far from the anchor the reminder is about.
    mutating func spendReminder(at date: Date) -> Double? {
        guard let owed = owedMeters else { return nil }
        owedMeters = nil
        remindersSent += 1
        // `date` is the wall clock and this counts in fix timestamps, so a post
        // must never move it back.
        quietSince = max(quietSince ?? date, date)
        baselineMeters = owed
        // Or the burst just spent would argue for the next reminder as well.
        samples.removeAll()
        return owed
    }

    /// Lets go of the reminder that is owed and spends nothing, for a reading
    /// the caller kept from this watch: what is owed may no longer be true.
    mutating func dropOwedReminder() {
        owedMeters = nil
    }

}

/// One pause's movement, counting a reminder only once its banner is posted. A
/// fix can arrive while the banner is with the notification centre, so for that
/// long the pause is watched both ways, uncounted and counted, and the answer
/// picks one.
nonisolated struct PausedMovement: Equatable, Sendable {
    private var watch = MovementWatch()
    /// ``watch`` with the banner now out already counted, or `nil` when none
    /// is out.
    private var watchIfPosted: MovementWatch?

    var owedMeters: Double? { watch.owedMeters }

    /// Answers whether to try reminding the hiker now. While a banner is out,
    /// only what is earned on top of it is worth another attempt.
    mutating func observe(awayMeters: Double, at date: Date) -> Bool {
        let isEarned = watch.observe(awayMeters: awayMeters, at: date)
        return watchIfPosted?.observe(awayMeters: awayMeters, at: date) ?? isEarned
    }

    mutating func dropOwedReminder() {
        watch.dropOwedReminder()
        watchIfPosted?.dropOwedReminder()
    }

    /// The distance to post about, or `nil` when nothing is owed. Every one
    /// is followed by ``bannerWasAnswered(posted:)``.
    mutating func startPosting(at date: Date) -> Double? {
        var counted = watch
        guard let meters = counted.spendReminder(at: date) else { return nil }
        watchIfPosted = counted
        return meters
    }

    mutating func bannerWasAnswered(posted: Bool) {
        if posted, let watchIfPosted { watch = watchIfPosted }
        watchIfPosted = nil
    }
}

/// A running recording's stillness, by
/// ``RecordingDistanceAccumulator/isStationary``, which the recording screen,
/// the energy policy and the saved distance already go by.
nonisolated struct StillnessWatch: Equatable, Sendable {
    private var stillSince: Date?
    private var hasReminded = false

    /// - Returns: whether to ask the hiker if they meant to stop. Once per
    ///   stop: only moving again re-arms it.
    mutating func observe(isStationary: Bool, at date: Date) -> Bool {
        guard isStationary else {
            stillSince = nil
            hasReminded = false
            return false
        }
        let since = stillSince ?? date
        stillSince = since
        guard !hasReminded,
              date.timeIntervalSince(since) >= MovementReminderPolicy.stillFor else { return false }
        hasReminded = true
        return true
    }
}
