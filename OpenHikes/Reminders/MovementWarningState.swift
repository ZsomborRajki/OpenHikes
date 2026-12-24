//
//  MovementWarningState.swift
//  OpenHikes
//
//  The once-only warnings. Whether an observation warrants a banner and whether
//  the hiker got one are two decisions, so the watch that would spend the
//  allowance is kept as a proposal until the banner is posted. A refusal leaves
//  the original watch unsaid, with its dwell.
//
//  A proposal's identity lasts as long as its condition. So the answer to a
//  slow prompt can use the latest facts, but cannot post for, or count against,
//  a departure or a walk that has replaced the one that asked.
//
//  A pause, the switch or an earlier finish leaves the condition under way, so
//  it cancels the proposal and does not remove it: a banner already on its way
//  still counts when it lands. Only an observation that warrants a banner by
//  itself makes a cancelled one eligible again.
//
//  The app's own question about leaving the trail needs no permission, so a
//  second watch counts the same departures for it, whatever becomes of the
//  banner.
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
        /// Run as the banner goes out, which a refusal can put off, for the
        /// name the trail has by then.
        let wording: @MainActor () -> MovementReminder
        let expiresAt: Date?
        /// Withdrawn, though its condition goes on: see this file's header.
        var isCancelled = false
    }

    private var offTrail = OffTrailWatch()
    /// For the app's own question: see this file's header.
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
        prepare(.pauseRecording, watch: .stillness(reported)) {
            MovementReminderWording.pauseRecording(stillFor: MovementReminderPolicy.stillFor)
        }
        return true
    }

    /// Whether to ask in the app about this departure: once, on the fix
    /// ``observeOffTrail(offRouteMeters:trailTitle:at:)`` first proposes its
    /// banner on. Shown every fix that one is.
    mutating func observeDeparture(offRouteMeters: Double?, at date: Date) -> Bool {
        offTrailQuestion.observed(offRouteMeters: offRouteMeters, at: date)
    }

    mutating func observeOffTrail(
        offRouteMeters: Double?,
        trailTitle: @escaping @MainActor () -> String,
        at date: Date
    ) -> Bool {
        // An unmatched fix says nothing, about a waiting warning either.
        guard let offRouteMeters, offRouteMeters.isFinite else { return false }
        var reported = offTrail
        guard reported.observed(offRouteMeters: offRouteMeters, at: date) else {
            offTrail = reported
            // Between the two thresholds a departure goes on: that neither
            // earns a new or a cancelled warning nor ends one that is waiting.
            if !reported.isOffTrail {
                pendingWarnings[.leftTheTrail] = nil
            } else if let warning = pendingWarnings[.leftTheTrail], !warning.isCancelled {
                prepare(.leftTheTrail, watch: warning.watch) {
                    MovementReminderWording.leftTheTrail(trailTitle: trailTitle(), offRouteMeters: offRouteMeters)
                }
            }
            return false
        }
        prepare(.leftTheTrail, watch: .offTrail(reported)) {
            MovementReminderWording.leftTheTrail(trailTitle: trailTitle(), offRouteMeters: offRouteMeters)
        }
        return true
    }

    mutating func estimateFinish(
        finishAt: Date,
        civilDusk: Date?,
        trailTitle: @escaping @MainActor () -> String,
        at date: Date
    ) -> Bool {
        var reported = dusk
        guard reported.observed(finishAt: finishAt, civilDusk: civilDusk, now: date),
              let civilDusk else {
            pendingWarnings[.afterDark]?.isCancelled = true
            return false
        }
        prepare(.afterDark, watch: .dusk(reported), expiresAt: civilDusk) {
            MovementReminderWording.afterDark(trailTitle: trailTitle(), finishAt: finishAt, civilDusk: civilDusk)
        }
        return true
    }

    /// The banner to post for proposal `id`, or `nil` if it no longer applies.
    func reminder(_ kind: MovementReminderKind, id: UUID, at date: Date) -> MovementReminder? {
        guard pendingID(for: kind) == id, let warning = pendingWarnings[kind] else { return nil }
        if let expiresAt = warning.expiresAt, date >= expiresAt { return nil }
        return warning.wording()
    }

    /// Counts proposal `id` as said, even one cancelled while its banner was
    /// out.
    ///
    /// - Returns: whether it counted. Not once what it was about is over.
    mutating func reminderPosted(_ kind: MovementReminderKind, id: UUID) -> Bool {
        guard let warning = pendingWarnings[kind], warning.id == id else { return false }
        pendingWarnings[kind] = nil
        switch warning.watch {
        case let .offTrail(reported): offTrail = reported
        case let .dusk(reported): dusk = reported
        case let .stillness(reported): stillness = reported
        }
        return true
    }

    /// Counts the after-dark warning as said, by an earlier launch.
    mutating func countDarkWarningAsSaid() {
        dusk = DuskWatch(hasReported: true)
    }

    mutating func resetRecording() {
        stillness = StillnessWatch()
        pendingWarnings[.pauseRecording] = nil
    }

    /// A departure that has earned its banner keeps its dwell, so that the next
    /// far fix says it.
    mutating func cancelWalkWarnings() {
        if pendingWarnings[.leftTheTrail] == nil { offTrail.restartDwell() }
        offTrailQuestion.restartDwell()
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
        _ kind: MovementReminderKind,
        watch: ReportedWatch,
        expiresAt: Date? = nil,
        wording: @escaping @MainActor () -> MovementReminder
    ) {
        pendingWarnings[kind] = PendingWarning(
            id: pendingWarnings[kind]?.id ?? UUID(),
            watch: watch,
            wording: wording,
            expiresAt: expiresAt
        )
    }
}
