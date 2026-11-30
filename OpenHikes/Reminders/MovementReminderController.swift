//
//  MovementReminderController.swift
//  OpenHikes
//
//  The one place that decides a reminder is owed, for both things a hiker
//  can have running.
//
//  One instance handed to the recorder and to the walk session rather than one
//  each, for the reason ``HikeLiveActivityController`` is one instance: the
//  precedence between them is only expressible by something that can see both.
//  **A recording outranks a followed trail** here exactly as it does on the
//  widget and the Lock Screen — a hiker recording their own track along an
//  imported route is one walk to them, and two banners about it, one asking
//  them to resume the recording and one asking them to resume the walk, would
//  be the app arguing with itself in a pocket.
//
//  What it owns is the state a pause needs and nothing else:
//
//  * **Where and when the pause began**, per subject. The recording's anchor
//    is a coordinate and the walk's is a distance along the route, which is
//    what lets the walk be watched with no sensor of its own — a paused walk
//    still receives matched fixes from the feeds that were already running,
//    and the distance those carry *is* the measurement. The moment is kept
//    beside it for both, because a fix taken before the pause is evidence
//    about the walk that led to it and not about the pause.
//  * **The watches**, which apply ``MovementReminderPolicy``'s thresholds and
//    hold the repeat allowance, the quiet period and any reminder earned but
//    not yet heard. See ``MovementWatch``.
//  * **The hiker's switch**, read on every decision rather than captured, so
//    turning reminders off mid-hike stops the next one instead of the one
//    after the next launch.
//
//  It owns no opinion about *whether the app can watch at all*. A paused
//  recording is watched only if the recorder keeps a feed alive for it, which
//  is what ``recordingDidPause(at:on:)`` answers, and a paused walk is watched
//  only for as long as fixes keep arriving from somewhere else. Both are
//  best-effort by construction: a reminder that never arrives is a hiker who
//  is no worse off than before this existed, which is the only failure mode
//  this feature is allowed to have.
//
//  The one thing it does own in that direction is giving a watch *back*. A
//  hiker who has refused notification permission cannot be sent anything, so
//  a recording paused under that refusal is spending a location feed on a
//  question with no audience — see
//  ``reconcileWithAuthorization(prompting:)``.
//

import CoreLocation
import Foundation
#if canImport(UIKit)
import OpenHikesData
import UIKit
#endif

@MainActor
final class MovementReminderController {
    /// A paused recording, and how far it has moved since.
    private struct PausedRecording {
        /// Tells this pause apart from any later one. The answer to a
        /// permission prompt arrives whenever the hiker gets round to
        /// reading it, and by then this may not be the pause that asked —
        /// see ``reconcileWithAuthorization(prompting:)`` and
        /// ``postResume(_:)``.
        let id = UUID()
        let anchor: CLLocationCoordinate2D
        let pausedAt: Date
        var watch = MovementWatch()
    }

    /// A paused walk. The anchor is a distance along the trail rather than a
    /// coordinate: the walk's own feeds speak in those, and a hiker who
    /// covers half a kilometre of the route with the walk paused is the case
    /// this exists for whether they went up it or back down it — which is why
    /// the displacement below is taken as an absolute value.
    private struct PausedWalk {
        /// Tells this pause apart from any later one, for the reason
        /// ``PausedRecording/id`` does.
        let id = UUID()
        let trailTitle: String
        let anchorDistance: Double
        /// When the walk was paused, which is the far side of the boundary a
        /// fix has to fall on to say anything about it — the walk's half of
        /// ``isMeasurable(_:since:)``.
        let pausedAt: Date
        var watch = MovementWatch()
    }

    /// A Resume reminder one pause has earned, on its way to the notification
    /// centre. Bound to that pause, which can be over by the time permission
    /// answers — see ``postResume(_:)``. The words are not here: they are read
    /// from the watch when the reminder goes out, which a refusal can put off
    /// for as long as the pause lasts.
    private struct ResumeAttempt: Equatable {
        let kind: MovementReminderKind
        let pauseID: UUID
    }

    private let notifier: any MovementReminderNotifying
    private let defaults: UserDefaults
    /// Re-read after permission, because dusk may pass while a prompt is up,
    /// and because a Resume reminder is timed and worded when it goes out.
    private let clock: @MainActor () -> Date

    /// Where the app becoming active is observed. A seam and
    /// nothing more: the app never passes anything but `.default`, and it
    /// covers only the *lifecycle* observation, because
    /// `UserDefaults.didChangeNotification` is posted by the system on
    /// `NotificationCenter.default` and a controller listening for it anywhere
    /// else would simply never hear it. A private centre is what lets a suite
    /// drive the registration itself rather than the reconciliation behind it,
    /// without posting a process-wide notification into a running test host.
    private let lifecycleCenter: NotificationCenter

    /// Whether a recording exists at all, asked rather than remembered. A
    /// closure for the reason ``TrailWalkSession`` takes one for the same
    /// question: the recorder is the single authority on it, and a second copy
    /// kept here could only ever disagree.
    ///
    /// Assigned rather than injected, because the recorder is handed *this*
    /// object and the two cannot each be built first. The composition root
    /// sets it as soon as the recorder exists; until it does the answer is
    /// "no recording", which is the safe direction — a walk reminder is
    /// suppressed by a recording, never caused by one.
    var hasActiveRecording: @MainActor () -> Bool = { false }

    private var pausedRecording: PausedRecording?
    private var pausedWalk: PausedWalk?
    /// The pause Auto-Pause made, while its banner waits to be shown. Its
    /// identity is what keeps a permission answer that arrives after the
    /// pause has ended from posting for it.
    private var autoPausedRecording: UUID?
    /// Eligibility and delivery are separate: permission can be refused, or
    /// arrive after the condition has changed. See ``MovementWarningState``.
    private var warnings = MovementWarningState()
    /// The warning and the Resume reminder whose banners are with the
    /// notification centre, spent and not yet answered. A refusal makes
    /// either owed again after the way back into the app has looked, so that
    /// looks at these too — see ``reconcileWithAuthorization(prompting:)``.
    private var postingWarning: (kind: MovementReminderKind, id: UUID)?
    private var postingResume: ResumeAttempt?

    /// What to do when a pause stops being watched for a reason the recorder
    /// has not heard about — today, the hiker turning the switch off with a
    /// pause already under way.
    ///
    /// Assigned by the recorder that holds this controller, for the reason
    /// ``hasActiveRecording`` is assigned rather than injected: the recorder
    /// is handed this object, so the two cannot each be built first. Until it
    /// is set the answer is "nothing to tear down", which is right for a
    /// controller no recorder is using.
    var watchingDidEnd: @MainActor () -> Void = { /* no recorder to tell */ }

    /// Told when the walk under way has been off its trail long enough to
    /// ask the hiker about it in the app, and when that is over: they are
    /// back on it, or have turned reminders off.
    ///
    /// The app's half of ``MovementReminderKind/leftTheTrail``. It is asked
    /// on the fix the banner is first tried on, once per departure, as the
    /// banner is said once — see ``OffTrailWatch`` — so the two are one
    /// event. It waits on no permission, because a question on the app's own
    /// screen needs none: a hiker who refused notifications is still asked
    /// when they next look. See ``MovementWarningState``.
    ///
    /// Assigned by the walk session this controller is handed to, for the
    /// reason ``hasActiveRecording`` is assigned rather than injected. Until
    /// it is set nobody is asked, which is right for a controller no walk
    /// session is using.
    var offTrailQuestionDidChange: @MainActor (_ isAsked: Bool) -> Void = { _ in /* no walk to ask about */ }

    /// Chains the notification-centre calls so a post and the withdrawal that
    /// follows it cannot land in the other order — the same reasoning, and the
    /// same shape, as `HikeLiveActivityController.pendingWork`.
    private var pendingWork: Task<Void, Never>?

    /// Both things that can silence a reminder, watched and held — see
    /// ``PreferenceObservation``, which owns the deregistration this used to
    /// spell out here.
    private let preferenceObservation = PreferenceObservation()

    /// The switch as ``reconcileWithPreferences()`` last saw it, read at
    /// init, so the sweep that turning it off owes runs once, on the write
    /// that moved it, and not again on every later write to the suite.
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

    /// The hiker's own switch, read fresh every time.
    var isEnabled: Bool {
        defaults.object(forKey: SettingsKey.movementRemindersEnabled) as? Bool
            ?? SettingsDefault.movementRemindersEnabled
    }

    /// Whether a paused recording is still worth a location feed, read at the
    /// moment the recorder actually parks its sensors.
    ///
    /// ``recordingDidPause(at:on:)`` answers the same question earlier, and
    /// the recorder cannot act on that answer until the pause is durably
    /// written on its journal queue. Everything that can overtake it happens
    /// in those milliseconds — a hiker refusing the permission prompt, most
    /// of all — so the answer that decides the sensors is taken here instead
    /// of carried across the wait.
    var isWatchingPausedRecording: Bool { pausedRecording != nil }
}

// MARK: - A paused recording

extension MovementReminderController {
    /// Arms the resume reminder for a recording that has just been paused.
    ///
    /// - Parameter coordinate: where the hiker was when they paused, which is
    ///   the recorder's last accepted point. `nil` when the recording had not
    ///   accepted one yet — a pause taken while still waiting for a first fix
    ///   — and there is nothing to measure a departure from.
    /// - Returns: whether the recorder should keep watching for movement.
    ///   `false` is the answer that leaves a pause exactly as expensive as it
    ///   was before this feature existed: no anchor or no switch means no
    ///   reminder can ever be sent, and a watch nobody will read is battery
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
        // Asked here rather than at launch: the hiker is holding the phone,
        // they have just tapped Pause, and the prompt is about that. `true`
        // is the answer for a pause nobody has refused *yet* — a refusal
        // arrives after this returns, and takes the watch back down itself.
        reconcileWithAuthorization(prompting: true)
        return true
    }

    /// A fix that arrived while the recording was paused.
    ///
    /// The watch is fed `location.timestamp` rather than the moment it was
    /// handed over — see ``isMeasurable(_:since:)`` for why the two differ.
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
            // Moving again takes the suggestion back down: it asked a question
            // the hiker has now answered with their feet.
            if !isStationary { withdraw(.pauseRecording) }
            return
        }
        postWarning(.pauseRecording)
    }

    /// The recording is running again — by the hiker's hand, by the button on
    /// the reminder, or by an intent. Either way the question is answered.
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
    /// Posted now and shown later, where every other reminder here is
    /// decided by a fix: a phone left on a table at home after the hike
    /// delivers none, and that is the recording this is for. Whatever ends
    /// the pause takes it back down, shown or not.
    ///
    /// Not posted again when the notification centre refuses it (#1682),
    /// unlike every reminder that a fix decides. The stop is the one moment it
    /// can be scheduled from: the phone it is for hears nothing more until the
    /// hiker walks on, which takes it down, or opens the app, which shows the
    /// paused recording itself.
    ///
    /// - Parameter stoppedAt: when the stop began, which the pause is counted
    ///   from.
    func recordingDidAutoPause(since stoppedAt: Date) {
        forgetAutoPause()
        guard isEnabled else { return }
        let pause = UUID()
        autoPausedRecording = pause
        enqueue { [weak self] in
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

    /// Anything that ends a pause Auto-Pause made has answered its banner: a
    /// walk on, a pause or a resume by hand, or the recording's end.
    private func forgetAutoPause() {
        autoPausedRecording = nil
        withdraw(.longAutoPause)
    }

    /// Whether a fix is evidence about *this* pause at all.
    ///
    /// Two rules, and the second is the one a pause makes necessary.
    ///
    /// A significant-location-change delivery can be hundreds of metres wide,
    /// and a displacement computed between two of those says nothing about
    /// whether the hiker moved. Dropped rather than softened: the next fix
    /// costs nothing to wait for, and the walk is not harmed by a reminder
    /// arriving one delivery later.
    ///
    /// And a fix taken *before* the pause began is not evidence of anything
    /// the hiker did since. Core Location says as much about
    /// `startMonitoringSignificantLocationChanges()`: the first event is
    /// commonly a cached one, and its timestamp is the only thing that says
    /// so. Without this a hiker who paused at a hut they had walked to
    /// half an hour earlier was told, one second later, that they had moved
    /// eight hundred metres — the cached fix from where they set off.
    private static func isMeasurable(_ location: CLLocation, since pausedAt: Date) -> Bool {
        location.horizontalAccuracy > 0
            && location.horizontalAccuracy <= MovementReminderPolicy.maximumFixAccuracy
            && CLLocationCoordinate2DIsValid(location.coordinate)
            && location.timestamp >= pausedAt
    }
}

// MARK: - A paused walk

extension MovementReminderController {
    /// Arms the resume reminder for a walk along a followed trail.
    ///
    /// No return value, unlike the recording's: there is nothing for the
    /// caller to turn on. A paused walk is watched by the feeds that were
    /// already running — the detail screen's follow loop in the foreground and
    /// ``BackgroundTrailTracker``'s significant-change deliveries behind it —
    /// so this costs no sensor and no battery, and it is silent for a hiker
    /// whose phone is in a pocket with background tracking off. That is the
    /// honest trade: the alternative is a second location feed for a walk that
    /// is deliberately the cheap half of this app.
    ///
    /// - Parameter date: when the walk was paused, taken from the record
    ///   rather than from the clock so a pause restored at launch is measured
    ///   from the moment the hiker tapped it.
    func walkDidPause(trailTitle: String, atDistance distance: Double, on date: Date) {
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
    /// - Parameter date: when the fix was *taken*. The feeds hand their own
    ///   timestamps through ``TrailWalkSession``, and both the boundary below
    ///   and ``MovementWatch``'s window need them to: a fix delivered after
    ///   the pause it was taken before is what the walk's whole first sample
    ///   used to be, and there is no earlier reading for the watch to reject
    ///   it against.
    func walkObserved(distanceAlongRoute distance: Double, at date: Date) {
        guard isEnabled, distance.isFinite, var paused = pausedWalk else { return }
        // The recording's rule, in the units a walk is watched in. Ground
        // covered before the hiker stopped is the walk that ended at the
        // pause, and offering it back to them as a reason to resume is the
        // app telling them they are moving while they stand at the hut.
        guard date >= paused.pausedAt else { return }
        // The recording wins outright. It is the walk that would be *lost* —
        // a follow is re-derived from the trail and the next fix — and it is
        // the one whose reminder the hiker can act on. The watch is not shown
        // this fix, so a reminder it is holding back is no longer known to be
        // true, and goes without costing the pause anything.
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

    /// A matched fix while the walk is *running*, and how far off the line it
    /// fell.
    ///
    /// The counterpart to ``walkObserved(distanceAlongRoute:at:)``, which
    /// watches a walk that is paused. This one watches a walk that is under
    /// way, which is the only state in which leaving the trail means
    /// anything: a paused walk's hiker is somewhere else on purpose.
    ///
    /// - Parameter offRouteMeters: `nil` for a fix that could not be matched.
    ///   That is absence of evidence rather than evidence of absence — see
    ///   ``OffTrailWatch/observed(offRouteMeters:at:)`` — and leaves the watch
    ///   untouched.
    func walkObserved(
        offRouteMeters: Double?,
        trailTitle: String,
        at date: Date
    ) {
        guard isEnabled else { return }
        // A hiker recording their own track is not following somebody else's
        // line, and the recording's own reminders are the ones they can act
        // on. The same precedence this type applies everywhere else, and for
        // the reason its header gives: two banners about one walk is the app
        // arguing with itself in a pocket.
        guard !hasActiveRecording() else { return }
        let wasOffTrail = warnings.isOffTrail
        let asksInApp = warnings.observeDeparture(offRouteMeters: offRouteMeters, at: date)
        let shouldRemind = warnings.observeOffTrail(
            offRouteMeters: offRouteMeters,
            trailTitle: trailTitle,
            at: date
        )
        // Rejoining takes the banner back down. A standing "Off the trail" is
        // a claim about *now*, and a hiker who has walked back onto the route
        // should not find it on the Lock Screen when they next look — nor a
        // question about leaving it waiting in the app.
        if wasOffTrail, !warnings.isOffTrail {
            withdraw(.leftTheTrail)
            offTrailQuestionDidChange(false)
        }
        // Ahead of the banner and whatever becomes of it: the app asks on its
        // own screen, which no permission stands in front of.
        if asksInApp { offTrailQuestionDidChange(true) }
        guard shouldRemind else { return }
        postWarning(.leftTheTrail)
    }

    /// The walk is over, or the hiker is no longer following anything.
    ///
    /// Separate from ``walkDidResumeOrEnd()`` because the two are about
    /// different walks: that one ends a *pause*, and a pause ending is when
    /// this watch starts mattering rather than when it stops.
    func walkDidStopFollowing() {
        warnings.stopFollowing()
        withdraw(.leftTheTrail)
        withdraw(.afterDark)
    }

    /// A fresh estimate of when the walk under way ends, against when the
    /// light goes.
    ///
    /// Suppressed by a recording for the reason every walk reminder is — see
    /// ``walkObserved(offRouteMeters:trailTitle:at:)`` — and by the hiker's
    /// switch. Said once per walk; ``walkDidStopFollowing()`` re-arms it.
    func walkFinishEstimated(
        finishAt: Date,
        civilDusk: Date?,
        trailTitle: String,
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
}

// MARK: - Talking to the notification centre

extension MovementReminderController {
    /// Turning the switch off stops the reminders *and* whatever is being
    /// spent to produce them.
    ///
    /// Reading the switch at each decision is not enough on its own, and this
    /// is the half that was missing: a pause has already told the recorder to
    /// keep a feed alive, and with When In Use authorization that feed is a
    /// continuous one holding a background activity session and the location
    /// indicator. Left running it would spend the rest of the pause producing
    /// fixes that no longer decide anything — the worst version of this
    /// feature, since the hiker has just said they do not want it.
    ///
    /// Idempotent and cheap on purpose, like
    /// `HikeLiveActivityController.reconcileWithPreferences()`:
    /// `UserDefaults.didChangeNotification` fires for every key in the suite
    /// and for same-value rewrites, so this runs far more often than the
    /// switch moves. A walk writes the suite on every matched fix
    /// (`BackgroundTrailTracker`'s `lastMatchedDistance`), so the sweep runs
    /// only when the switch goes from on to off, and every other call is one
    /// boolean read and a comparison. Withdrawing every kind again while it
    /// stays off would take down nothing the first pass left up, at a chained
    /// task and two notification-centre calls a kind, per fix.
    ///
    /// The reverse is deliberately not symmetric. Turning reminders back on
    /// mid-pause does not start a watch: there is no anchor — the pause it
    /// would be measured from happened while the app was not looking — and a
    /// watch armed at the hiker's *current* position would quietly measure
    /// the wrong thing. The next pause is watched normally.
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
        // The question the app asks about leaving the trail is a reminder
        // like the banner beside it, and goes with it.
        offTrailQuestionDidChange(false)
        if wasWatching { watchingDidEnd() }
    }

    /// Watches both things that can silence a reminder, each by the only means
    /// that reports it — see ``PreferenceObservation`` for which means.
    ///
    /// Unlike the Live Activity controller's pair, the two halves here ask
    /// *different* questions: the hiker's switch is a preference to reconcile
    /// against, and iOS's permission has to be re-asked, which is a request
    /// rather than a read. `prompting: false` is what keeps coming back into
    /// the app from putting a system alert in front of somebody who did not
    /// touch anything.
    private func observePreferences() {
        preferenceObservation.observe(
            lifecycleCenter: lifecycleCenter,
            defaults: defaults,
            onForeground: { [weak self] in self?.reconcileWithAuthorization(prompting: false) },
            onDefaultsChange: { [weak self] in self?.reconcileWithPreferences() }
        )
    }

    /// A Resume reminder belongs to the pause that earned it, and permission
    /// can outlast that pause. Check the attempt before the ask, so a finished
    /// pause puts up no prompt, and again after it, immediately before posting,
    /// so the answer cannot post for a pause that ended, was replaced or was
    /// outranked while it waited. Both run on the queue, so the withdrawal
    /// that ended the pause still lands after this attempt.
    ///
    /// Nothing is spent until both have passed. An attempt that was refused
    /// or dropped was heard by nobody, so its pause keeps the allowance and
    /// the reminder stays owed, for ``reconcileWithAuthorization(prompting:)``
    /// or for the next attempt ``MovementWatch`` allows. So does one the
    /// notification centre refuses after it was spent: see
    /// ``refund(_:to:)``.
    private func postResume(_ attempt: ResumeAttempt) {
        enqueue { [weak self] in
            guard let self, mayPostResume(attempt), await notifier.authorize() else { return }
            await postAuthorizedResume(attempt)
        }
    }

    private func postAuthorizedResume(_ attempt: ResumeAttempt) async {
        guard mayPostResume(attempt), let taken = takeResume(attempt.kind) else { return }
        postingResume = attempt
        defer { postingResume = nil }
        if await notifier.post(taken.reminder) { return }
        refund(taken.spending, to: attempt)
    }

    /// Gives a pause back the reminder a refused banner spent (#1682), as a
    /// refused permission would have left it — see
    /// ``MovementWatch/refund(_:)``. The spend came before the post, which
    /// keeps overlapping attempts to one banner, and the refusal can land
    /// after the pause it was spent for has ended or been replaced: then
    /// there is nothing of this one's to give back, and a newer pause is not
    /// touched.
    private func refund(_ spending: MovementWatch.Spending, to attempt: ResumeAttempt) {
        switch attempt.kind {
        case .resumeRecording:
            guard var paused = pausedRecording, paused.id == attempt.pauseID else { return }
            paused.watch.refund(spending)
            pausedRecording = paused
        case .resumeWalk:
            guard var paused = pausedWalk, paused.id == attempt.pauseID else { return }
            paused.watch.refund(spending)
            pausedWalk = paused
        default:
            return
        }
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

    /// Spends the allowance and words the reminder, with no suspension between
    /// the check before it and the post after it, so a second attempt finds
    /// nothing left to send. Answers what was spent as well, for a refusal
    /// to give back.
    private func takeResume(
        _ kind: MovementReminderKind
    ) -> (reminder: MovementReminder, spending: MovementWatch.Spending)? {
        let now = clock()
        switch kind {
        case .resumeRecording:
            guard var paused = pausedRecording, let spending = paused.watch.spend(at: now) else { return nil }
            pausedRecording = paused
            let reminder = MovementReminderWording.resumeRecording(
                movedMeters: spending.meters,
                pausedFor: now.timeIntervalSince(paused.pausedAt)
            )
            return (reminder, spending)
        case .resumeWalk:
            guard var paused = pausedWalk, let spending = paused.watch.spend(at: now) else { return nil }
            pausedWalk = paused
            let reminder = MovementReminderWording.resumeWalk(
                trailTitle: paused.trailTitle,
                movedMeters: spending.meters
            )
            return (reminder, spending)
        default:
            return nil
        }
    }

    /// Permission does not spend a once-only warning. Revalidate its current
    /// condition and subject after the ask, then commit immediately before
    /// posting so another queued attempt finds no allowance left to spend.
    /// A banner the notification centre refuses takes its commitment back,
    /// while the departure, walk or stop it was about lasts, so the next
    /// observation that qualifies says it (#1682) — see
    /// ``MovementWarningState/retract(_:id:)``.
    private func postWarning(_ kind: MovementReminderKind) {
        guard let id = warnings.pendingID(for: kind) else { return }
        enqueue { [weak self] in
            guard let self, mayPostWarning(kind), warnings.pendingID(for: kind) == id,
                  await notifier.authorize() else { return }
            await postAuthorizedWarning(kind, id: id)
        }
    }

    private func postAuthorizedWarning(_ kind: MovementReminderKind, id: UUID) async {
        guard mayPostWarning(kind), let reminder = warnings.take(kind, id: id, at: clock()) else { return }
        postingWarning = (kind, id)
        defer { postingWarning = nil }
        if await notifier.post(reminder) { return }
        warnings.retract(kind, id: id)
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
        enqueue { [weak self] in self?.notifier.withdraw(kind) }
    }

    /// Asks iOS whether a reminder can be delivered at all, and gives the
    /// watch back if it cannot.
    ///
    /// This is the half the hiker's switch cannot see. ``isEnabled`` is read
    /// on every decision, but iOS's own answer is not a default and cannot be
    /// read without asking: a hiker who refuses the prompt — or who refused
    /// it months ago, so no prompt even appears — leaves a pause armed for a
    /// banner that can never arrive. For the recording that is not merely
    /// pointless, it is expensive: with When In Use authorization the feed a
    /// pause keeps alive holds a background activity session and the location
    /// indicator for as long as the pause lasts. A refusal is the hiker
    /// saying no as plainly as the switch does, and it has to cost them the
    /// same nothing.
    ///
    /// Only the recording's watch is given back. A paused walk spends no
    /// sensor of its own — it reads fixes the app was producing anyway — so
    /// there is nothing to reclaim, and dropping its anchor would only lose a
    /// reminder the hiker could still enable permission for from Settings.
    /// Undelivered once-only warnings also keep their condition, so returning
    /// from Settings with permission enabled can post one that still applies.
    /// Its identity, current eligibility and dusk deadline are checked after
    /// the silent permission request, just as they are after a prompt. A Resume
    /// reminder a refusal held back gets the same retry and the same checks.
    /// It does not wait out the quiet period, which paces asking again: this
    /// is a check rather than a question, and the reminder was already owed.
    /// A banner still on its way is included, because the queue runs this
    /// after its answer and a refusal makes it owed again (#1682). Posting it
    /// then checks what it is owed afresh, so one the system took, or a
    /// repeat of one already listed, finds nothing left to send.
    ///
    /// - Parameter prompting: whether the hiker may be asked. True at a
    ///   pause, which is a question about something they are doing right now;
    ///   false on the way back into the foreground, where the only new
    ///   information is a permission revoked or given in iOS Settings, and a
    ///   prompt would be the app asking again about a pause taken half an
    ///   hour ago.
    ///   The foreground observer in ``observePreferences()`` is what passes
    ///   `false`; a suite drives both halves — this call for the policy, and
    ///   a post on the controller's own `lifecycleCenter` for the observer
    ///   that reaches it. The same choice `OrphanedActivityTests` makes, and
    ///   for the same reason.
    ///
    /// Enqueued rather than awaited, for the reason every other call to the
    /// notifier is: a pause has a journal write and a Live Activity update to
    /// get on with. The recorder reads ``isWatchingPausedRecording`` when it
    /// parks its sensors rather than waiting on this.
    ///
    /// Which is why the pause's identity is captured and checked again on the
    /// other side. The notification centre takes as long as the hiker does
    /// to read a prompt, and a denial that lands after they have resumed —
    /// or resumed, walked on and paused again — would otherwise park the
    /// sensors of a recording that is running, or take a watch from a pause
    /// nobody refused.
    func reconcileWithAuthorization(prompting: Bool) {
        let watched = pausedRecording?.id
        let pendingWarnings = warnings.pending + (postingWarning.map { [$0] } ?? [])
        let heldBack = owedResumes + (postingResume.map { [$0] } ?? [])
        guard prompting || watched != nil || !pendingWarnings.isEmpty || !heldBack.isEmpty else { return }
        enqueue { [weak self] in
            guard let self else { return }
            let mayPost = prompting
                ? await notifier.authorize()
                : await notifier.canPost()
            if mayPost {
                // Initial warning attempts registered their categories even
                // when denied. This retry needs only the silent permission
                // check above; returning from Settings must never prompt.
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

    /// Runs `work` after whatever was asked for before it.
    ///
    /// A `Task {}` on a `@MainActor` type is main-actor work, which is what
    /// this is: the notifier is main-actor isolated and every call it makes
    /// either suspends or is a cheap cross-process message. See the
    /// repository instructions on why that is not the bare-`Task` hazard.
    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = pendingWork
        pendingWork = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    /// Waits for everything asked for so far, for a suite that has to read
    /// what the notifier was told.
    func settle() async {
        await pendingWork?.value
    }
}
