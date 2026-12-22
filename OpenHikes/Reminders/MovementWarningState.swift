//
//  MovementWarningState.swift
//  OpenHikes
//
//  The once-only warnings have two decisions: whether the latest observation
//  warrants a banner, and whether the hiker got it. Keep the watch that would
//  spend the allowance as a proposal until the notification centre has taken
//  the banner. A refusal, of permission or of the banner, leaves the original
//  watch unsaid without losing its dwell time, and the proposal waiting.
//
//  The proposal's identity belongs to its uninterrupted condition. A rejoin,
//  movement or an ended subject removes it; another eligible observation
//  updates its wording while keeping the identity. An answer to a slow
//  permission prompt can therefore use the latest facts, but cannot post for
//  a departure or walk that replaced the one that asked, and a banner that
//  lands after its condition ended counts against nothing newer.
//
//  A pause, the switch or an earlier finish leaves the departure or the walk
//  under way, so it cancels the proposal rather than removing it: a banner
//  already on its way still counts when it lands. Only an observation that
//  warrants a banner by itself makes a cancelled proposal eligible again.
//
//  Leaving the trail is also asked about in the app, and that needs nobody's
//  permission. So a second watch counts the same departures for it, shown
//  every fix the first is and committed as it observes: the question is asked
//  on the fix the banner is first tried on, once per departure, whatever
//  becomes of the banner.
//

import Foundation

struct MovementWarningState {
    private enum ReportedWatch {
        case offTrail(OffTrailWatch)
        case dusk(DuskWatch)
        case stillness(StillnessWatch)
    }

    private struct PendingWarning {
        let id: UUID
        let watch: ReportedWatch
        let reminder: MovementReminder
        let expiresAt: Date?
        /// Set by what withdraws a banner without ending its condition — see
        /// this file's header.
        var isCancelled = false
    }

    private var offTrail = OffTrailWatch()
    /// The departures ``offTrail`` counts, as the app's own question counts
    /// them — see this file's header.
    private var offTrailQuestion = OffTrailWatch()
    private var dusk = DuskWatch()
    private var stillness = StillnessWatch()
    private var pendingWarnings: [MovementReminderKind: PendingWarning] = [:]
    var isOffTrail: Bool { offTrail.isOffTrail }

    var pending: [(kind: MovementReminderKind, id: UUID)] {
        MovementReminderKind.allCases.compactMap { kind in
            pendingID(for: kind).map { (kind, $0) }
        }
    }

    func pendingID(for kind: MovementReminderKind) -> UUID? {
        guard let warning = pendingWarnings[kind], !warning.isCancelled else { return nil }
        return warning.id
    }

    mutating func observeStillness(isStationary: Bool, at date: Date) -> Bool {
        var reported = stillness
        guard reported.observe(isStationary: isStationary, at: date) else {
            stillness = reported
            pendingWarnings[.pauseRecording] = nil
            return false
        }
        prepare(
            MovementReminderWording.pauseRecording(stillFor: MovementReminderPolicy.stillFor),
            watch: .stillness(reported)
        )
        return true
    }

    /// Whether this fix is the one a departure becomes worth asking the hiker
    /// about on: once per departure, on the fix
    /// ``observeOffTrail(offRouteMeters:trailTitle:at:)`` first proposes its
    /// banner on. Shown every fix that one is.
    mutating func observeDeparture(offRouteMeters: Double?, at date: Date) -> Bool {
        offTrailQuestion.observed(offRouteMeters: offRouteMeters, at: date)
    }

    mutating func observeOffTrail(offRouteMeters: Double?, trailTitle: String, at date: Date) -> Bool {
        // An unmatched fix says nothing new, including about a warning that
        // is already waiting for permission. The watch follows the same rule.
        guard let offRouteMeters, offRouteMeters.isFinite else { return false }
        var reported = offTrail
        guard reported.observed(offRouteMeters: offRouteMeters, at: date) else {
            offTrail = reported
            // The hysteresis band preserves an established departure. It
            // cannot mature a new warning or a cancelled one, but it cannot
            // cancel an already mature one either; only a true rejoin ends it.
            if !reported.isOffTrail {
                pendingWarnings[.leftTheTrail] = nil
            } else if let warning = pendingWarnings[.leftTheTrail], !warning.isCancelled {
                prepare(
                    MovementReminderWording.leftTheTrail(trailTitle: trailTitle, offRouteMeters: offRouteMeters),
                    watch: warning.watch
                )
            }
            return false
        }
        prepare(
            MovementReminderWording.leftTheTrail(trailTitle: trailTitle, offRouteMeters: offRouteMeters),
            watch: .offTrail(reported)
        )
        return true
    }

    mutating func estimateFinish(
        finishAt: Date,
        civilDusk: Date?,
        trailTitle: String,
        at date: Date
    ) -> Bool {
        var reported = dusk
        guard reported.observed(finishAt: finishAt, civilDusk: civilDusk, now: date),
              let civilDusk else {
            pendingWarnings[.afterDark]?.isCancelled = true
            return false
        }
        prepare(
            MovementReminderWording.afterDark(trailTitle: trailTitle, finishAt: finishAt, civilDusk: civilDusk),
            watch: .dusk(reported),
            expiresAt: civilDusk
        )
        return true
    }

    /// The banner to post for proposal `id`, or `nil` if it no longer applies.
    func reminder(_ kind: MovementReminderKind, id: UUID, at date: Date) -> MovementReminder? {
        guard pendingID(for: kind) == id, let warning = pendingWarnings[kind] else { return nil }
        if let expiresAt = warning.expiresAt, date >= expiresAt { return nil }
        return warning.reminder
    }

    /// Counts proposal `id` as said. Its banner is on the hiker's screen, so
    /// one cancelled while the banner was out counts as well.
    mutating func reminderPosted(_ kind: MovementReminderKind, id: UUID) {
        guard let warning = pendingWarnings[kind], warning.id == id else { return }
        pendingWarnings[kind] = nil
        switch warning.watch {
        case let .offTrail(reported): offTrail = reported
        case let .dusk(reported): dusk = reported
        case let .stillness(reported): stillness = reported
        }
    }

    mutating func resetRecording() {
        stillness = StillnessWatch()
        pendingWarnings[.pauseRecording] = nil
    }

    mutating func cancelWalkWarnings() {
        pendingWarnings[.leftTheTrail]?.isCancelled = true
        pendingWarnings[.afterDark]?.isCancelled = true
    }

    mutating func stopFollowing() {
        offTrail.reset()
        offTrailQuestion.reset()
        dusk.reset()
        pendingWarnings[.leftTheTrail] = nil
        pendingWarnings[.afterDark] = nil
    }

    private mutating func prepare(
        _ reminder: MovementReminder,
        watch: ReportedWatch,
        expiresAt: Date? = nil
    ) {
        pendingWarnings[reminder.kind] = PendingWarning(
            id: pendingWarnings[reminder.kind]?.id ?? UUID(),
            watch: watch,
            reminder: reminder,
            expiresAt: expiresAt
        )
    }
}
