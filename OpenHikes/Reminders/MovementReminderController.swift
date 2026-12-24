//
//  MovementReminderController.swift
//  OpenHikes
//
//  The one place that decides a reminder is owed, for a recording and for a
//  followed walk. One instance for both, because a recording outranks a
//  followed trail, and only something that sees both can keep to that.
//
//  Reminders are best-effort. A paused recording is watched only while the
//  recorder keeps a feed alive for it, which ``recordingDidPause(at:on:)``
//  answers, and a paused walk only by fixes that arrive anyway.
//

import CoreLocation
import Foundation
#if canImport(UIKit)
import OpenHikesData
import UIKit
#endif

@MainActor
final class MovementReminderController {
    private struct PausedRecording {
        /// Tells this pause apart from a later one, because the answer to a
        /// permission prompt can arrive after the pause that asked is over.
        let id = UUID()
        let anchor: CLLocationCoordinate2D
        let pausedAt: Date
        var watch = PausedMovement()
    }

    /// The anchor is a distance along the trail, which is what the walk's feeds
    /// give.
    private struct PausedWalk {
        /// As ``PausedRecording/id``.
        let id = UUID()
        let trailTitle: @MainActor () -> String
        let anchorDistance: Double
        /// A fix taken before this says nothing about the pause.
        let pausedAt: Date
        var watch = PausedMovement()
    }

    /// A Resume reminder one pause has earned. It is worded as it goes out,
    /// which a refusal can put off for as long as the pause lasts.
    private struct ResumeAttempt: Equatable {
        let kind: MovementReminderKind
        let pauseID: UUID
    }

    private let notifier: any MovementReminderNotifying
    private let defaults: UserDefaults
    /// Read again after permission: dusk may have passed while the prompt was
    /// up, and a Resume reminder is worded as it goes out.
    private let clock: @MainActor () -> Date

    /// Where the app becoming active is observed. A suite passes a centre of
    /// its own, so that it posts nothing process-wide. Writes to the defaults
    /// are always observed on `.default`, where the system posts them.
    private let lifecycleCenter: NotificationCenter

    /// Whether a recording exists, asked of the recorder, which is the only
    /// authority on it. Assigned and not injected, because the recorder is
    /// handed this object.
    var hasActiveRecording: @MainActor () -> Bool = { false }

    private var pausedRecording: PausedRecording?
    private var pausedWalk: PausedWalk?
    /// The pause Auto-Pause made, while its banner waits. Its identity keeps a
    /// permission answer that comes after the pause from posting for it.
    private var autoPausedRecording: UUID?
    private var warnings = MovementWarningState()
    /// The warning whose banner is with the notification centre. It still reads
    /// as unsaid, so without this every fix would queue another attempt.
    private var warningBeingPosted: UUID?

    /// Told when a pause stops being watched for a reason the recorder has not
    /// heard about: reminders turned off, or notifications refused. Assigned as
    /// ``hasActiveRecording`` is.
    var watchingDidEnd: @MainActor () -> Void = { /* no recorder to tell */ }

    /// Told when to ask, in the app, about a walk that has left its trail, and
    /// when that is over: the hiker is back on it, or has turned reminders off.
    ///
    /// Asked on the fix the *Off the trail* banner is first tried on, once per
    /// departure, whatever iOS says of notifications. Assigned by the walk
    /// session as ``hasActiveRecording`` is by the recorder's owner.
    var offTrailQuestionDidChange: @MainActor (_ isAsked: Bool) -> Void = { _ in /* no walk to ask about */ }

    /// Told once the after-dark banner is out, for the walk it was about to
    /// keep. Assigned as ``offTrailQuestionDidChange`` is.
    var darkWarningWasGiven: @MainActor () -> Void = { /* no walk to keep it */ }

    /// In order, so that a post and the withdrawal that follows it cannot land
    /// the other way round.
    private let notifierCalls = TaskChain()

    private let preferenceObservation = PreferenceObservation()

    /// The switch as ``reconcileWithPreferences()`` last saw it.
    private var wasEnabled = true

    init(
        notifier: any MovementReminderNotifying,
        defaults: UserDefaults = .standard,
        lifecycleCenter: NotificationCenter = .default,
        clock: @escaping @MainActor () -> Date = Date.init
    ) {
        self.notifier = notifier
        self.defaults = defaults
        self.lifecycleCenter = lifecycleCenter
        self.clock = clock
        wasEnabled = isEnabled
        observePreferences()
    }

    /// Read fresh every time, so that turning reminders off mid-hike stops the
    /// next one.
    var isEnabled: Bool {
        defaults.isOn(.movementReminders)
    }

    /// Read when the recorder parks its sensors, and not carried over from
    /// ``recordingDidPause(at:on:)``: the pause is journalled in between, and a
    /// refused prompt can land meanwhile.
    var isWatchingPausedRecording: Bool { pausedRecording != nil }
}

// MARK: - A paused recording

extension MovementReminderController {
    /// Arms the resume reminder for a recording that has just been paused.
    ///
    /// - Parameter coordinate: the recorder's last accepted point. `nil` when
    ///   it has none, and so nothing to measure a departure from.
    /// - Returns: whether the recorder should keep watching for movement.
    ///   `false` when no reminder could be sent, and the watch would be battery
    ///   spent for nothing.
    @discardableResult func recordingDidPause(
        at coordinate: CLLocationCoordinate2D?,
        on date: Date
    ) -> Bool {
        warnings.resetRecording()
        withdraw(.pauseRecording)
        forgetAutoPause()
        guard isEnabled, let coordinate, CLLocationCoordinate2DIsValid(coordinate) else {
            pausedRecording = nil
            return false
        }
        pausedRecording = PausedRecording(anchor: coordinate, pausedAt: date)
        // Asked here and not at launch: the hiker has just tapped Pause, and
        // the prompt is about that. A refusal arrives after this returns, and
        // takes the watch down itself.
        reconcileWithAuthorization(prompting: true)
        return true
    }

    /// A fix that arrived while the recording was paused.
    func recordingObserved(_ location: CLLocation) {
        guard isEnabled, var paused = pausedRecording else { return }
        guard Self.isMeasurable(location, since: paused.pausedAt) else { return }
        let moved = RouteGeometry.distanceMeters(
            from: paused.anchor,
            to: location.coordinate
        )
        let shouldRemind = paused.watch.observe(
            awayMeters: moved,
            at: location.timestamp
        )
        pausedRecording = paused
        guard shouldRemind else { return }
        postResume(ResumeAttempt(kind: .resumeRecording, pauseID: paused.id))
    }

    /// The running recording's own answer to whether the hiker is moving.
    func recordingObserved(isStationary: Bool, at date: Date) {
        guard isEnabled else { return }
        guard warnings.observeStillness(isStationary: isStationary, at: date) else {
            // Moving again answers the suggestion.
            if !isStationary { withdraw(.pauseRecording) }
            return
        }
        postWarning(.pauseRecording)
    }

    /// The recording is running again, whoever resumed it.
    func recordingDidResume() {
        pausedRecording = nil
        withdraw(.resumeRecording)
        forgetAutoPause()
    }

    /// The recording is over, has failed, or was discarded.
    func recordingDidEnd() {
        pausedRecording = nil
        warnings.resetRecording()
        withdraw(.resumeRecording)
        withdraw(.pauseRecording)
        forgetAutoPause()
    }

    /// Posts the banner a long auto-pause is owed, to be shown
    /// ``MovementReminderPolicy/autoPausedFor`` after the stop began.
    ///
    /// Posted now and shown later, because a phone left on a table after the
    /// hike delivers no fix to decide it by. Whatever ends the pause takes it
    /// back down, shown or not. For the same reason it is not tried again when
    /// the notification centre refuses it.
    ///
    /// - Parameter stoppedAt: when the stop began.
    func recordingDidAutoPause(since stoppedAt: Date) {
        forgetAutoPause()
        guard isEnabled else { return }
        let pause = UUID()
        autoPausedRecording = pause
        notifierCalls.append { [weak self] in
            guard let self, mayPostLongAutoPause(pause), await notifier.authorize(),
                  mayPostLongAutoPause(pause) else { return }
            var reminder = MovementReminderWording.longAutoPause(pausedFor: MovementReminderPolicy.autoPausedFor)
            reminder.delay = stoppedAt
                .addingTimeInterval(MovementReminderPolicy.autoPausedFor)
                .timeIntervalSince(clock())
            await notifier.post(reminder)
        }
    }

    /// The hiker walked on from a pause Auto-Pause made.
    func recordingAutoPauseDidEnd() {
        forgetAutoPause()
    }

    private func mayPostLongAutoPause(_ pause: UUID) -> Bool {
        isEnabled && autoPausedRecording == pause
    }

    /// Whatever ends a pause Auto-Pause made has answered its banner.
    private func forgetAutoPause() {
        autoPausedRecording = nil
        withdraw(.longAutoPause)
    }

    /// Whether a fix is evidence about this pause.
    ///
    /// A significant change can be hundreds of metres wide, and the first one
    /// delivered is commonly a cached fix from before the pause, which only its
    /// timestamp gives away. It would tell the hiker they had moved by the walk
    /// that led to the pause.
    private static func isMeasurable(_ location: CLLocation, since pausedAt: Date) -> Bool {
        location.horizontalAccuracy > 0
            && location.horizontalAccuracy <= MovementReminderPolicy.maximumFixAccuracy
            && CLLocationCoordinate2DIsValid(location.coordinate)
            && location.timestamp >= pausedAt
    }
}

// MARK: - A paused walk

extension MovementReminderController {
    /// Arms the resume reminder for a walk along a followed trail. A paused
    /// walk has no feed of its own, so this answers nothing: it is watched by
    /// the fixes that arrive anyway, and is silent without them.
    ///
    /// - Parameter trailTitle: read as the reminder is worded, for the name the
    ///   trail has by then.
    /// - Parameter date: from the record and not the clock, so that a pause
    ///   restored at launch is measured from when the hiker made it.
    func walkDidPause(
        trailTitle: @autoclosure @escaping @MainActor () -> String,
        atDistance distance: Double,
        on date: Date
    ) {
        warnings.cancelWalkWarnings()
        guard isEnabled, distance.isFinite else {
            pausedWalk = nil
            return
        }
        pausedWalk = PausedWalk(
            trailTitle: trailTitle,
            anchorDistance: distance,
            pausedAt: date
        )
        reconcileWithAuthorization(prompting: true)
    }

    /// A fix that matched the trail while the walk was paused.
    ///
    /// - Parameter date: when the fix was taken, not when it arrived.
    func walkObserved(distanceAlongRoute distance: Double, at date: Date) {
        guard isEnabled, distance.isFinite, var paused = pausedWalk else { return }
        // Ground covered before the pause is no reason to resume.
        guard date >= paused.pausedAt else { return }
        // The recording is the walk that would be lost, and its reminder the
        // one the hiker can act on. The watch is not shown this fix, so what it
        // is holding back may no longer be true.
        guard !hasActiveRecording() else {
            paused.watch.dropOwedReminder()
            pausedWalk = paused
            return
        }
        let moved = abs(distance - paused.anchorDistance)
        let shouldRemind = paused.watch.observe(awayMeters: moved, at: date)
        pausedWalk = paused
        guard shouldRemind else { return }
        postResume(ResumeAttempt(kind: .resumeWalk, pauseID: paused.id))
    }

    /// The walk is following again, or is over.
    func walkDidResumeOrEnd() {
        pausedWalk = nil
        withdraw(.resumeWalk)
    }

    /// A fix while the walk is under way, and how far off the line it fell.
    ///
    /// - Parameter offRouteMeters: `nil` for a fix that could not be matched:
    ///   see ``OffTrailWatch/observed(offRouteMeters:at:)``.
    /// - Parameter trailTitle: read as the banner is worded, as a pause's is.
    func walkObserved(
        offRouteMeters: Double?,
        trailTitle: @autoclosure @escaping @MainActor () -> String,
        at date: Date
    ) {
        guard isEnabled else { return }
        // A hiker recording their own track is not following this line.
        guard !hasActiveRecording() else { return }
        let wasOffTrail = warnings.isOffTrail
        let asksInApp = warnings.observeDeparture(offRouteMeters: offRouteMeters, at: date)
        let shouldRemind = warnings.observeOffTrail(
            offRouteMeters: offRouteMeters,
            trailTitle: trailTitle,
            at: date
        )
        // *Off the trail* is a claim about now, so rejoining takes the banner
        // and the app's question down.
        if wasOffTrail, !warnings.isOffTrail {
            withdraw(.leftTheTrail)
            offTrailQuestionDidChange(false)
        }
        // Ahead of the banner, which waits on a permission this does not need.
        if asksInApp { offTrailQuestionDidChange(true) }
        guard shouldRemind else { return }
        postWarning(.leftTheTrail)
    }

    /// The walk is over, or the hiker is no longer following anything. Apart
    /// from ``walkDidResumeOrEnd()``, which ends a pause, and a pause's end is
    /// when the off-trail watch starts to matter.
    func walkDidStopFollowing() {
        warnings.stopFollowing()
        withdraw(.leftTheTrail)
        withdraw(.afterDark)
    }

    /// A fresh estimate of when the walk under way ends, against when the light
    /// goes. Said once per walk: ``walkDidStopFollowing()`` re-arms it.
    func walkFinishEstimated(
        finishAt: Date,
        civilDusk: Date?,
        trailTitle: @autoclosure @escaping @MainActor () -> String,
        at date: Date
    ) {
        guard isEnabled, !hasActiveRecording() else { return }
        guard warnings.estimateFinish(
            finishAt: finishAt,
            civilDusk: civilDusk,
            trailTitle: trailTitle,
            at: date
        ) else { return }
        postWarning(.afterDark)
    }

    /// The walk just taken up had its after-dark warning in an earlier launch.
    func walkWasWarnedOfDark() {
        warnings.countDarkWarningAsSaid()
    }
}

// MARK: - Talking to the notification centre

extension MovementReminderController {
    /// Turning the switch off stops the reminders and what is being spent on
    /// them: a watched pause can be holding a continuous feed and the location
    /// indicator.
    ///
    /// Called for every write to the defaults, which a followed walk makes on
    /// each matched fix, so the sweep runs only as the switch goes from on to
    /// off.
    ///
    /// Turning it back on starts no watch. A pause under way has lost its
    /// anchor, and one taken where the hiker is now would measure the wrong
    /// thing.
    func reconcileWithPreferences() {
        let isEnabled = isEnabled
        defer { wasEnabled = isEnabled }
        guard wasEnabled, !isEnabled else { return }
        let wasWatching = pausedRecording != nil
        pausedRecording = nil
        pausedWalk = nil
        autoPausedRecording = nil
        warnings.resetRecording()
        warnings.cancelWalkWarnings()
        for kind in MovementReminderKind.allCases { withdraw(kind) }
        // The app's question about leaving the trail is a reminder too.
        offTrailQuestionDidChange(false)
        if wasWatching { watchingDidEnd() }
    }

    /// Coming back into the app asks about permission again, and must not
    /// prompt.
    private func observePreferences() {
        preferenceObservation.observe(
            lifecycleCenter: lifecycleCenter,
            defaults: defaults,
            onForeground: { [weak self] in self?.reconcileWithAuthorization(prompting: false) },
            onDefaultsChange: { [weak self] in self?.reconcileWithPreferences() }
        )
    }

    /// Posts a Resume reminder if its pause still owes it. Checked before the
    /// ask, so that a finished pause puts up no prompt, and again after it,
    /// because the answer can outlast the pause. Both run on the queue, so the
    /// withdrawal that ended the pause still lands after this.
    ///
    /// Counted only once the banner is posted: see ``MovementWatch``.
    private func postResume(_ attempt: ResumeAttempt) {
        notifierCalls.append { [weak self] in
            guard let self, mayPostResume(attempt), await notifier.authorize() else { return }
            await postAuthorizedResume(attempt)
        }
    }

    private func postAuthorizedResume(_ attempt: ResumeAttempt) async {
        guard mayPostResume(attempt), let reminder = startResume(attempt.kind) else { return }
        let posted = await notifier.post(reminder)
        // The pause may be over, and the banner counts against no other.
        if pausedRecording?.id == attempt.pauseID { pausedRecording?.watch.bannerWasAnswered(posted: posted) }
        if pausedWalk?.id == attempt.pauseID { pausedWalk?.watch.bannerWasAnswered(posted: posted) }
    }

    private func mayPostResume(_ attempt: ResumeAttempt) -> Bool {
        guard isEnabled, owedResumes.contains(attempt) else { return false }
        return attempt.kind != .resumeWalk || !hasActiveRecording()
    }

    /// What each pause has earned and nobody has heard yet.
    private var owedResumes: [ResumeAttempt] {
        var owed: [ResumeAttempt] = []
        if let paused = pausedRecording, paused.watch.owedMeters != nil {
            owed.append(ResumeAttempt(kind: .resumeRecording, pauseID: paused.id))
        }
        if let paused = pausedWalk, paused.watch.owedMeters != nil {
            owed.append(ResumeAttempt(kind: .resumeWalk, pauseID: paused.id))
        }
        return owed
    }

    /// Words the reminder a pause owes, as it is about to be posted.
    private func startResume(_ kind: MovementReminderKind) -> MovementReminder? {
        let now = clock()
        switch kind {
        case .resumeRecording:
            guard let pausedAt = pausedRecording?.pausedAt,
                  let meters = pausedRecording?.watch.startPosting(at: now) else { return nil }
            return MovementReminderWording.resumeRecording(
                movedMeters: meters,
                pausedFor: now.timeIntervalSince(pausedAt)
            )
        case .resumeWalk:
            guard let trailTitle = pausedWalk?.trailTitle,
                  let meters = pausedWalk?.watch.startPosting(at: now) else { return nil }
            return MovementReminderWording.resumeWalk(trailTitle: trailTitle(), movedMeters: meters)
        default:
            return nil
        }
    }

    /// Posts a once-only warning if it still applies after the ask, and counts
    /// it once its banner is posted. See ``MovementWarningState``.
    private func postWarning(_ kind: MovementReminderKind) {
        guard let id = warnings.pendingID(for: kind), id != warningBeingPosted else { return }
        notifierCalls.append { [weak self] in
            guard let self, mayPostWarning(kind), warnings.pendingID(for: kind) == id,
                  await notifier.authorize() else { return }
            await postAuthorizedWarning(kind, id: id)
        }
    }

    private func postAuthorizedWarning(_ kind: MovementReminderKind, id: UUID) async {
        guard mayPostWarning(kind), let reminder = warnings.reminder(kind, id: id, at: clock()) else { return }
        warningBeingPosted = id
        defer { warningBeingPosted = nil }
        guard await notifier.post(reminder), warnings.reminderPosted(kind, id: id) else { return }
        if kind == .afterDark { darkWarningWasGiven() }
    }

    private func mayPostWarning(_ kind: MovementReminderKind) -> Bool {
        guard isEnabled else { return false }
        switch kind {
        case .leftTheTrail, .afterDark: return pausedWalk == nil && !hasActiveRecording()
        case .pauseRecording: return pausedRecording == nil
        default: return false
        }
    }

    private func withdraw(_ kind: MovementReminderKind) {
        notifierCalls.append { [weak self] in self?.notifier.withdraw(kind) }
    }

    /// Asks iOS whether a reminder can be shown, and stops watching the paused
    /// recording if it cannot: with When In Use access that watch keeps the
    /// location feed and its indicator running for a banner that never comes.
    ///
    /// A paused walk keeps its watch, which costs nothing. Warnings and Resume
    /// reminders that a refusal held back are tried again, if they still apply.
    ///
    /// The answer can take as long as the hiker does, so the pause is compared
    /// by its id afterwards: a refusal must not stop a recording that is
    /// running again.
    ///
    /// - Parameter prompting: `true` at a pause. `false` on the way back into
    ///   the app, where only a change made in Settings is news and a prompt
    ///   would be about a pause long past.
    func reconcileWithAuthorization(prompting: Bool) {
        let watched = pausedRecording?.id
        let pendingWarnings = warnings.pending
        let heldBack = owedResumes
        guard prompting || watched != nil || !pendingWarnings.isEmpty || !heldBack.isEmpty else { return }
        notifierCalls.append { [weak self] in
            guard let self else { return }
            let mayPost = prompting
                ? await notifier.authorize()
                : await notifier.canPost()
            if mayPost {
                // The first attempts registered the categories, even when
                // refused, so this needs no more than the answer above.
                for warning in pendingWarnings {
                    await postAuthorizedWarning(warning.kind, id: warning.id)
                }
                for attempt in heldBack {
                    await postAuthorizedResume(attempt)
                }
            } else if let watched, pausedRecording?.id == watched {
                pausedRecording = nil
                watchingDidEnd()
            }
        }
    }

    /// Waits for everything asked for so far. For the suites.
    func settle() async {
        await notifierCalls.settle()
    }
}
