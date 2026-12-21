//
//  HikeLiveActivityController.swift
//  OpenHikes
//
//  Decides when a Live Activity starts, when it is worth an update, and when
//  it ends — for both things a hiker can have running.
//
//  Every one of those is a *policy* question rather than an ActivityKit one,
//  which is why they are here and not in `SystemHikeActivityPresenter`. The
//  framework half cannot be exercised by a hosted unit test — ActivityKit
//  refuses outright under `xcodebuild test` — so the seam is what makes the
//  interesting behaviour reachable at all.
//
//  The rules it applies, each naming its counterpart elsewhere in this
//  project where it has one:
//
//  - **A recording outranks a followed trail.** They can genuinely overlap —
//    a hiker records their own track along an imported route — and the system
//    shows one activity. The recording wins because it is the thing that would
//    be *lost*: a follow can be re-derived from the trail and a fix, and a
//    recording cannot. This is the same precedence `TrailWidgetEntry` already
//    applies to the home screen widget, and it is applied here so the two
//    surfaces cannot disagree about which walk is happening.
//
//  - **Updates are throttled, and status changes bypass the throttle.** Same
//    shape as `BackgroundTrailTracker`'s foreground feed, and for the same
//    reason: a per-fix update would spend the system's budget on distance
//    changes too small to see, while pausing or losing the trail changes what
//    the activity *says* and has to arrive at once. The bypass has a floor of
//    its own, because a hiker flapping on and off the route with ordinary GPS
//    noise would otherwise take it on every fix.
//
//  - **The two kinds of status change are floored separately, and a change
//    nothing will re-offer is not floored at all.** They used to share one
//    clock, which let a hiker stepping off the route consume the flip and a
//    pause seconds later be refused by it — and a refused pause is refused for
//    good, because `HikeRecorder.pause()` stops the location sensors, so no
//    later fix arrives to carry the correction. The panel went on reading
//    "Recording", with its self-ticking clock still running, until the hiker
//    resumed or stopped. Two clocks fix the interference; ``stopsTheFixStream``
//    fixes the permanence. See ``updateReason(to:from:now:)``. A refusal drawn
//    for one of the panel's buttons is floored on a third clock, for the same
//    two reasons — see ``noteControlRefusal(_:)``.
//
//  - **The elapsed clock is never a reason to update.** It ticks by itself —
//    see `HikeActivityAttributes.ContentState.timerStart`.
//
//  Both of the hiker's switches are *watched* rather than merely read, which
//  is the one thing here that is not a policy question. Reading them on the
//  next call is enough while a walk is running, because a walk produces fixes;
//  it is not enough for a panel left behind by a killed launch, which produces
//  nothing and so would never reach a call. See ``reconcileWithPreferences()``.
//

import Foundation
import Observation
import OpenHikesShared
#if canImport(UIKit)
import UIKit
#endif

/// One walk's activity, prepared by whichever subsystem owns it: the recorder
/// for a recording, the trail tracker for a follow.
///
/// A pair rather than two arguments so the controller cannot be handed a state
/// belonging to different attributes than the ones beside it.
struct HikeActivityRequest {
    let attributes: HikeActivityAttributes
    let state: HikeActivityAttributes.ContentState

    /// The same request, carrying what the panel should say about the last
    /// tap on one of its buttons.
    ///
    /// The refusal belongs to the *controller* rather than to whichever
    /// subsystem built the request — the recorder does not know a button was
    /// pressed — so it is applied here on the way out rather than plumbed
    /// through every caller.
    func carrying(_ refusal: HikeActivityControlRefusal?) -> Self {
        var state = state
        state.controlRefusal = refusal
        return Self(attributes: attributes, state: state)
    }
}

@MainActor
@Observable
final class HikeLiveActivityController {
    /// The floor under an ordinary update.
    ///
    /// A hiker at a normal pace covers the 25 m distance threshold in about
    /// twenty seconds, so in practice the two agree rather than one dominating
    /// — which is the point. Shorter and the app spends the system's budget on
    /// a Lock Screen nobody is looking at; longer and a hiker who *does* look
    /// sees a figure from the last village.
    static let minimumUpdateInterval: TimeInterval = 20

    /// The floor under the status-change bypass. The first flip is immediate;
    /// a second one waits. Directly modelled on
    /// `BackgroundTrailTracker.statusFlipInterval`, which exists because GPS
    /// noise around the follow threshold otherwise flips on every fix.
    ///
    /// One value, applied to each kind of status change on a clock of its own
    /// — so the aggregate worst case is what the repository's rate policy
    /// already documents, one flip per ten seconds per kind, rather than a
    /// second number nothing else in the app knows about.
    static let minimumFlipInterval: TimeInterval = 10

    /// When the system should start telling the hiker this is old news.
    ///
    /// Shorter for a recording: it updates once a fix, so ten minutes of
    /// silence means the fixes have stopped. A follow is throttled to
    /// three-quarters of a minute in the foreground and to
    /// significant-location-change events in the background, so half an hour
    /// without one is an ordinary walk in a valley rather than a fault.
    static let recordingStaleAfter: TimeInterval = 10 * 60
    static let followingStaleAfter: TimeInterval = 30 * 60

    /// How long a finished walk's final figures stay on the Lock Screen.
    ///
    /// Long enough to be read once the phone comes out of a pocket, short
    /// enough not to become furniture. A *discarded* recording gets `nil`
    /// instead — there is no result to show, and leaving one up would claim a
    /// hike was saved.
    static let finishedDismissAfter: TimeInterval = 5 * 60

    @ObservationIgnored private let presenter: any HikeActivityPresenting
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: @Sendable () -> Date

    /// Where the app becoming active is observed. A seam and
    /// nothing more: the app never passes anything but `.default`, and it
    /// covers only the *lifecycle* observation, because
    /// `UserDefaults.didChangeNotification` is posted by the system on
    /// `NotificationCenter.default` and a controller listening for it anywhere
    /// else would simply never hear it. A private centre is what lets a suite
    /// drive the registration itself rather than the reconciliation behind it,
    /// without posting a process-wide notification into a running test host.
    @ObservationIgnored private let lifecycleCenter: NotificationCenter

    /// What this process believes is on screen. Not authoritative on its own —
    /// an activity outlives the process that started it — which is why
    /// ``SystemHikeActivityPresenter`` adopts a running activity rather than
    /// requesting a second one.
    ///
    /// That adoption happens on `start` and nowhere else, so it covers a walk
    /// that carries on across a relaunch and not one that ends there.
    /// ``endUnowned(_:)`` is the other half.
    @ObservationIgnored private var current: HikeActivityRequest?
    /// Counts the panels ``current`` has stood for, so a start that the
    /// system refuses clears ``current`` only while it still stands for that
    /// start's panel, and never one that a later start or end replaced.
    @ObservationIgnored private var panelGeneration: UInt64 = 0
    /// The walk ActivityKit last refused to start, with what it asked to
    /// show, and when. A refusal from the background repeats until the hiker
    /// brings the app forward, so the walk is asked for again at the update
    /// interval rather than at every fix, and on coming to the front with
    /// what it last asked to show (``offerRefusedStart()``). See
    /// ``startRefused(_:generation:)``.
    @ObservationIgnored private var refusedStart: (request: HikeActivityRequest, at: Date)?
    @ObservationIgnored private var lastUpdateAt: Date?
    /// When a run-state change last landed, and when an on/off-route change
    /// last did. Two clocks rather than one: they are driven by different
    /// things at wildly different rates — a deliberate tap against GPS noise —
    /// and sharing a floor let either starve the other.
    @ObservationIgnored private var lastRunStateFlipAt: Date?
    @ObservationIgnored private var lastRouteFlipAt: Date?
    /// When a refusal was last pushed — a third clock, for the third kind of
    /// change, so that neither of the others can hold one back. See
    /// ``noteControlRefusal(_:)``.
    @ObservationIgnored private var lastRefusalAt: Date?
    /// What the panel should be saying about the last button tap, carried
    /// onto every push until the run state proves it is no longer true.
    ///
    /// Belongs to ``current`` and to nothing after it: it is taken only while
    /// a panel is up to draw it, and cleared with the rest of that panel's
    /// state when it ends or is replaced. A refusal that outlived its panel
    /// used to reach the next recording's first interval update, telling a
    /// hiker whose walk had started perfectly well about a tap on a panel
    /// that was already gone.
    @ObservationIgnored private var pendingRefusal: HikeActivityControlRefusal?

    /// Chains the framework calls so they land in the order they were asked
    /// for. ActivityKit's `update` and `end` are `async`, and two of them
    /// started independently would resume in either order — which is how an
    /// activity ends up showing the older of two states, or outliving the
    /// `end` that was supposed to remove it. The same reasoning, and the same
    /// shape, as `BackgroundTrailTracker`'s `fixPublishTask` chain.
    @ObservationIgnored private var pendingWork: Task<Void, Never>?
    @ObservationIgnored private var workSequence: UInt64 = 0

    /// A resume the flip floor held back, waiting for the floor to lift —
    /// see ``holdIfResume(_:over:now:)``. Cancelled by anything that lands
    /// and by the panel ending or being replaced.
    @ObservationIgnored private var heldResume: Task<Void, Never>?
    /// How a held resume waits for its floor. `Task.sleep` in the app; a
    /// suite hands in a wait it ends itself, so it moves its clock instead
    /// of sleeping.
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void

    /// Both halves of ``isEnabled``, watched and held — see
    /// ``PreferenceObservation``, which owns the deregistration this used to
    /// spell out here.
    @ObservationIgnored private let preferenceObservation = PreferenceObservation()

    init(
        presenter: any HikeActivityPresenting,
        defaults: UserDefaults = .standard,
        clock: @escaping @Sendable () -> Date = { Date() },
        lifecycleCenter: NotificationCenter = .default,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.presenter = presenter
        self.defaults = defaults
        self.clock = clock
        self.lifecycleCenter = lifecycleCenter
        self.sleep = sleep
        observePreferences()
    }

    /// Whether the hiker wants these at all. Two switches, and both have to
    /// say yes: the app's own, and the system's per-app one, which the hiker
    /// owns and the app can only read.
    var isEnabled: Bool {
        preferenceEnabled && presenter.areActivitiesEnabled
    }

    /// The app's own switch, read on every call rather than captured, so
    /// turning it off in Settings takes effect on the next fix.
    var preferenceEnabled: Bool {
        defaults.object(forKey: SettingsKey.liveActivitiesEnabled) as? Bool
            ?? SettingsDefault.liveActivitiesEnabled
    }

    /// The walk this controller currently has on screen, if any. A test seam
    /// and the answer to "is a follow allowed to start", which is the same
    /// question.
    var activeSubject: HikeActivityAttributes.Subject? {
        current?.attributes.subject
    }

    // MARK: Updates

    /// Starts, updates, or ignores — whichever the request and the current
    /// state call for.
    ///
    /// Safe to call at fix rate: the throttle below is what makes it so, and
    /// callers are deliberately not expected to do that arithmetic themselves.
    func update(_ request: HikeActivityRequest) {
        guard isEnabled else {
            // The app switch can be turned off mid-walk, and an activity
            // already on screen has to come down with it rather than freeze.
            // Unguarded now: `endAll` decides for itself whether there is
            // anything to do, and it also reaches panels this process does not
            // hold — which a `current != nil` test here would have hidden
            // again on exactly the launch that needs it most.
            endAll()
            return
        }
        guard accepts(request.attributes.subject) else { return }
        guard let current, current.attributes.describesSameWalk(as: request.attributes) else {
            if mayRequest(request.attributes) { start(request) }
            return
        }
        let now = clock()
        guard let reason = updateReason(
            to: request.state,
            from: current.state,
            now: now
        ) else {
            holdIfResume(request, over: current.state, now: now)
            return
        }
        // Whatever lands supersedes a resume still waiting: a later resume
        // carries the newer figures, and a pause undoes it.
        heldResume?.cancel()
        heldResume = nil
        switch reason {
        case .runStateChanged:
            lastRunStateFlipAt = now
            // The run state changing *is* the proof that whatever a panel
            // button asked for has happened, so the refusal it may have been
            // showing has stopped being true.
            pendingRefusal = nil
        case .routeStatusChanged: lastRouteFlipAt = now
        case .intervalElapsed: break
        }
        lastUpdateAt = now
        // The attributes are carried across too: a trail renamed mid-walk
        // keeps its running activity — ActivityKit cannot deliver new
        // attributes — but this process should stop believing the old name.
        let outgoing = request.carrying(pendingRefusal)
        self.current = outgoing
        enqueue { [presenter] in
            await presenter.update(
                outgoing.state,
                staleAfter: Self.staleAfter(for: outgoing.attributes.subject)
            )
        }
    }

    /// A panel button could not do what it said, so say so on the panel.
    ///
    /// The only way a `LiveActivityIntent` has of reporting anything: there is
    /// no dialog on a Lock Screen and no `continueInForeground(_:)` — see
    /// ``HikeActivityControlRefusal``.
    ///
    /// Pushed immediately rather than waiting for the next fix. This is a
    /// status flip in the sense ``minimumFlipInterval`` exists for — the hiker
    /// just touched the panel and is looking at it — so it bypasses the
    /// twenty-second update floor exactly as a pause does, and pays the
    /// ten-second one instead, on a clock of its own (``lastRefusalAt``).
    ///
    /// Its own clock because the run state's held the first refusal back. A
    /// Resume refused within ten seconds of the Pause before it found that
    /// Pause's flip still on the floor, and the refusal was held for good:
    /// the walk it was refused for is paused, or failed, and takes no fixes,
    /// so nothing pushed again to carry it. So the first refusal a panel
    /// shows is always sent. One it already shows is not sent again, so a
    /// button tapped over and over costs nothing; only a different refusal
    /// inside the floor waits, carried by ``pendingRefusal`` on the next push.
    ///
    /// Dropped when there is no panel to say it on, rather than kept for
    /// whichever one comes next — see ``pendingRefusal``. A cold launch made to
    /// run the tap loses nothing by that: the coordinator settles recovery
    /// before it acts, and recovery republishes, so a live recording's panel
    /// has been adopted by the time a refusal gets here.
    func noteControlRefusal(_ refusal: HikeActivityControlRefusal) {
        guard isEnabled, let showing = current else { return }
        pendingRefusal = refusal
        guard showing.state.controlRefusal != refusal else { return }
        let now = clock()
        guard elapsed(since: lastRefusalAt, now: now, atLeast: Self.minimumFlipInterval)
        else { return }
        lastRefusalAt = now
        lastUpdateAt = now
        let request = showing.carrying(refusal)
        current = request
        enqueue { [presenter] in
            await presenter.update(
                request.state,
                staleAfter: Self.staleAfter(for: request.attributes.subject)
            )
        }
    }

    /// Ends the activity for `subject`, if that is the one running.
    ///
    /// Guarded rather than unconditional because both callers can fire for a
    /// walk that already lost the screen to a higher-ranked one — a follow
    /// ending while a recording is up must not take the recording down with
    /// it.
    ///
    /// - Parameter finalState: what to leave on screen. `nil` means *nothing*
    ///   rather than "reuse the last one": a discarded recording has no result
    ///   to show, and a caller that wants the closing figures knows them
    ///   better than this does — its last update is up to a throttle interval
    ///   old.
    func end(
        subject: HikeActivityAttributes.Subject,
        finalState: HikeActivityAttributes.ContentState? = nil,
        dismissAfter: TimeInterval? = nil
    ) {
        if refusedStart?.request.attributes.subject == subject { refusedStart = nil }
        guard let current, current.attributes.subject == subject else { return }
        finish(finalState: finalState, dismissAfter: dismissAfter)
    }

    /// Ends whatever is running, whatever it is — including a panel this
    /// process never started. For leaving the feature entirely: a switch
    /// turned off, or a store that can no longer say what the hiker is doing.
    ///
    /// **Unconditional in kind, and deliberately unlike ``endUnowned(_:)``'s
    /// caller in `HikeRecorder.endRecordingActivity(_:)`.** That one sweeps
    /// `.recording` only, because a followed trail left by a previous launch
    /// is still a walk the hiker is on and the tracker adopts it back on the
    /// next matched fix. Here the hiker has said they want none of this on
    /// their Lock Screen, so there is nothing left for either kind to be
    /// *right about*. The two are not an inconsistency to be reconciled: one
    /// answers "this recording is gone" and the other answers "take all of it
    /// off my screen", and they should not be made to match.
    ///
    /// Both kinds are swept even when ``current`` held one of them, because
    /// ``SystemHikeActivityPresenter`` adopts on `describesSameWalk(as:)` —
    /// the exact walk, not the kind — so a relaunch that starts recording
    /// session B while session A's panel is still live legitimately has two
    /// recordings on screen and holds a handle to only one.
    func endAll(dismissAfter: TimeInterval? = nil) {
        refusedStart = nil
        if current != nil {
            finish(finalState: nil, dismissAfter: dismissAfter)
        }
        for kind in HikeActivityKind.allCases {
            endUnowned(kind)
        }
    }

    /// Takes down a panel of `kind` that this process did not put there.
    ///
    /// The escape hatch for a relaunch. ``current`` is what *this* process
    /// believes, and after a cold start it believes nothing — so `end` and
    /// `endAll`, which both open by consulting it, do nothing at all against a
    /// panel the hiker can plainly see. Two paths reach exactly that: a
    /// recording whose journal is gone by the time `recoverOpenSession` looks
    /// for it, and a `fail(_:endLocationUpdates:)` that lands before a session
    /// exists at all.
    ///
    /// Two guards and one rule, in the order they matter:
    ///
    /// - **Owned is not unowned.** If this process is presenting a walk of
    ///   this kind then `end(subject:finalState:dismissAfter:)` is the path,
    ///   and it can leave a final panel where this cannot. Read synchronously,
    ///   because ``current`` is main-actor state the caller has just decided
    ///   about. ``endAll(dismissAfter:)`` clears it before sweeping, which is
    ///   what lets it through.
    /// - **Nothing on screen, nothing to do.** ``HikeActivityPresenting``'s
    ///   `activeSubject` answers from the system rather than from a handle,
    ///   which is what makes this answerable at all in a fresh process. Read
    ///   *inside* the chain rather than before it, because it is the framework
    ///   that answers it and an `end` queued ahead of this one has not run
    ///   yet: evaluating it early would refuse a follow that a recording is
    ///   still shadowing, and would re-sweep something already taken down.
    /// - **Targeted, never unconditional.** A follow started by the previous
    ///   launch is still a walk the hiker is on, and the tracker will adopt
    ///   it back on the next matched fix; sweeping it because a *recording*
    ///   turned out not to exist would take down something valid and then
    ///   flicker it back. This is the same precedence rule `accepts` applies,
    ///   read from the other end. ``endAll(dismissAfter:)`` is the deliberate
    ///   exception and argues itself there.
    ///
    /// Deliberately *not* gated on ``isEnabled``. Those two switches decide
    /// whether the app may put something on the hiker's Lock Screen; nothing
    /// about them makes it right to leave a stale panel there once it is. A
    /// hiker who turned the feature off mid-hike is the one person most
    /// entitled to have it removed — and since ``reconcileWithPreferences()``
    /// runs precisely when `isEnabled` has gone false, that is now
    /// load-bearing rather than merely defensible.
    ///
    /// A refused start of `kind` is forgotten first: its walk is over, and
    /// with no panel to its name this is the only end it gets.
    func endUnowned(_ kind: HikeActivityKind) {
        if kind.matches(refusedStart?.request.attributes.subject) { refusedStart = nil }
        guard !kind.matches(current?.attributes.subject) else { return }
        enqueue { [presenter] in
            guard kind.matches(presenter.activeSubject) else { return }
            await presenter.endUnowned(kind)
        }
    }

    /// Re-asks both of the hiker's switches and takes everything down if
    /// either has gone to no.
    ///
    /// The trigger this feature was missing. ``preferenceEnabled`` is read on
    /// every call rather than captured, which is enough *while a walk is
    /// running* because a walk produces fixes and every fix reaches
    /// ``update(_:)``. A panel left behind by a killed launch produces
    /// nothing: no recorder is running, no trail is being followed, so nothing
    /// ever calls ``update(_:)`` and the switch may as well not exist. A
    /// hiker who relaunches, sees the stale panel, and goes to Settings to
    /// turn Live Activities off is doing the most explicit thing a person can
    /// do to ask for it to go away, and before this the app ignored them until
    /// the panel's own ten-minute stale date expired.
    ///
    /// Idempotent and cheap on purpose: `UserDefaults.didChangeNotification`
    /// fires for *every* key in the suite and for same-value rewrites, so this
    /// runs far more often than the switch actually changes. When the feature
    /// is on it is one boolean read; when it is off and nothing is running it
    /// is two enqueued closures that return without touching the framework.
    func reconcileWithPreferences() {
        guard !isEnabled else { return }
        endAll()
    }

    /// Watches both halves of ``isEnabled``, each by the only means that
    /// reports it — see ``PreferenceObservation`` for which means, and why the
    /// two cannot be collapsed into one.
    ///
    /// Both halves ask the same question here: whether the app's switch and
    /// the system's still agree that a panel may be on screen.
    private func observePreferences() {
        preferenceObservation.observe(
            lifecycleCenter: lifecycleCenter,
            defaults: defaults,
            onForeground: { [weak self] in
                self?.reconcileWithPreferences()
                self?.offerRefusedStart()
            },
            onDefaultsChange: { [weak self] in self?.reconcileWithPreferences() }
        )
    }

    // MARK: Policy

    /// Whether `subject` may take the screen from whatever holds it.
    ///
    /// A recording always may. A follow may only if nothing else is running,
    /// or if the follow itself already is — see the precedence rule in the
    /// file header.
    private func accepts(_ subject: HikeActivityAttributes.Subject) -> Bool {
        guard let active = current?.attributes.subject else { return true }
        if subject.isRecording { return true }
        return !active.isRecording
    }

    /// Why this state is worth an update, or `nil` for "it isn't".
    ///
    /// An enum rather than a `Bool` because the answers have different
    /// consequences: each kind of status change resets a floor of its own, and
    /// an ordinary one resets neither.
    private enum UpdateReason {
        case runStateChanged
        case routeStatusChanged
        case intervalElapsed
    }

    /// Whether entering `runState` stops the input that would carry a retry.
    ///
    /// This is the whole reason a run-state change is treated differently from
    /// an on/off-route one. Every refusal here is silent, and the *only* thing
    /// that ever corrects one is the next call arriving with the same
    /// difference still outstanding — `current` is deliberately not advanced
    /// when an update is dropped. That works for anything the fix pipeline
    /// keeps offering. It does not work for a transition that turns the fix
    /// pipeline off: `HikeRecorder.pause()` calls `stopLocationSensors()`, and
    /// a finished walk has no sensors at all, so a refusal there is permanent
    /// and the panel keeps claiming the walk is under way — with the
    /// self-ticking `Text(timerInterval:)` still counting, because `RunState`
    /// is what says whether that timer may run.
    ///
    /// Resuming is the opposite and stays floored: sensors restart, so the
    /// very next fix re-offers the change. A hiker who stands still offers no
    /// fix, so a floored resume is also held and offered again the moment
    /// the floor lifts — see ``holdIfResume(_:over:now:)``.
    private static func stopsTheFixStream(
        _ runState: HikeActivityAttributes.ContentState.RunState
    ) -> Bool {
        switch runState {
        case .paused, .finished: true
        case .running: false
        }
    }

    /// Two floors, each on its own clock, plus the unfloored escape above.
    ///
    /// Weighed and rejected: letting a run-state change bypass the floor
    /// unconditionally. It cannot flap at GPS rates — it comes from a tap —
    /// but it can be *hammered*, and `NSSupportsLiveActivitiesFrequentUpdates`
    /// is deliberately absent, so the ordinary budget is all there is to spend.
    /// A floor on the resume alone is enough to bound the pair: updates are
    /// emitted only when the run state actually differs from what is on
    /// screen, and a dropped update leaves `current` where it was, so pauses
    /// and resumes strictly alternate. Flooring one of the two therefore
    /// floors the alternation — at most one run-state update per
    /// ``minimumFlipInterval``, which is exactly the ceiling the route floor
    /// already imposes on its own kind.
    private func updateReason(
        to state: HikeActivityAttributes.ContentState,
        from previous: HikeActivityAttributes.ContentState,
        now: Date
    ) -> UpdateReason? {
        if state.runState != previous.runState,
           Self.stopsTheFixStream(state.runState)
               || elapsed(since: lastRunStateFlipAt, now: now, atLeast: Self.minimumFlipInterval) {
            return .runStateChanged
        }
        if (state.offRouteMeters == nil) != (previous.offRouteMeters == nil),
           elapsed(since: lastRouteFlipAt, now: now, atLeast: Self.minimumFlipInterval) {
            return .routeStatusChanged
        }
        guard elapsed(since: lastUpdateAt, now: now, atLeast: Self.minimumUpdateInterval),
              state.warrantsUpdate(comparedTo: previous)
        else { return nil }
        return .intervalElapsed
    }

    /// Whether `interval` has passed since `date`, treating "never" as "yes" —
    /// the first flip and the first update are both free.
    private func elapsed(
        since date: Date?,
        now: Date,
        atLeast interval: TimeInterval
    ) -> Bool {
        date.map { now.timeIntervalSince($0) >= interval } ?? true
    }

    private static func staleAfter(
        for subject: HikeActivityAttributes.Subject
    ) -> TimeInterval {
        subject.isRecording ? recordingStaleAfter : followingStaleAfter
    }

    // MARK: Transitions

    private func start(_ request: HikeActivityRequest) {
        let replaced = current
        current = request
        panelGeneration &+= 1
        let generation = panelGeneration
        heldResume?.cancel()
        heldResume = nil
        let now = clock()
        lastUpdateAt = now
        lastRunStateFlipAt = nil
        lastRouteFlipAt = nil
        lastRefusalAt = nil
        // Whatever the replaced panel was saying about its buttons, this one's
        // have not been pressed.
        pendingRefusal = nil
        enqueue { [weak self, presenter] in
            // Ended first and awaited, not fired alongside: two activities of
            // the same attributes type can be on screen at once, and a
            // recording that arrives while a follow is up must replace it
            // rather than join it.
            if replaced != nil {
                await presenter.end(finalState: nil, dismissAfter: nil)
            }
            let isRunning = await presenter.start(
                request.attributes,
                state: request.state,
                staleAfter: Self.staleAfter(for: request.attributes.subject)
            )
            if isRunning {
                self?.refusedStart = nil
            } else {
                self?.startRefused(request, generation: generation)
            }
        }
    }

    /// Forgets a panel the system would not put up, so the walk asks again.
    ///
    /// Left in ``current``, the refused panel took every later figure for its
    /// walk to an `update` with nothing to address, and nothing ever asked
    /// for it again, so one refusal cost the panel for the whole walk. A
    /// recording started from Siri, the Action button or Control Center on a
    /// locked phone is refused that way, because its request is made from the
    /// background. Cleared, the next update for the walk starts it again once
    /// ``minimumUpdateInterval`` has passed (``mayRequest(_:)``), and any
    /// other walk's at once. Coming to the front asks again straight away
    /// (``offerRefusedStart()``).
    ///
    /// Only while ``current`` still stands for the refused start: a start or
    /// an end queued behind it has already moved on, and owns what is there.
    private func startRefused(_ request: HikeActivityRequest, generation: UInt64) {
        guard panelGeneration == generation else { return }
        refusedStart = (request, clock())
        current = nil
        heldResume?.cancel()
        heldResume = nil
        pendingRefusal = nil
    }

    /// Whether a walk with nothing on screen may ask ActivityKit for a panel
    /// now: always, unless the system refused this same walk within
    /// ``minimumUpdateInterval``.
    private func mayRequest(_ attributes: HikeActivityAttributes) -> Bool {
        guard let refusedStart, refusedStart.request.attributes.describesSameWalk(as: attributes) else {
            return true
        }
        return elapsed(since: refusedStart.at, now: clock(), atLeast: Self.minimumUpdateInterval)
    }

    /// Asks again, on coming to the front, for the walk the system refused,
    /// with what it last asked to show.
    ///
    /// In front, a request is no longer one from the background, so the
    /// refusal that held it back no longer holds. Waiting for the walk's next
    /// update was not enough: a recording is republished as the app comes
    /// forward, but a followed trail is offered again only by its next
    /// matched fix that clears `BackgroundTrailTracker`'s publication gate,
    /// and by none at all while the hiker stands still or wanders off the
    /// line. The figures may be a little old; the walk's next update corrects
    /// them, as it would any panel's.
    ///
    /// Not once the refused panel would itself have gone stale, nor for a
    /// walk that has ended since (every end forgets the refusal, and
    /// ``forgetRefusedFollow(hikeID:)`` does for a follow), nor over a panel
    /// that has taken the screen since.
    private func offerRefusedStart() {
        guard let refused = refusedStart else { return }
        refusedStart = nil
        let subject = refused.request.attributes.subject
        guard current == nil, isEnabled,
              !elapsed(since: refused.at, now: clock(), atLeast: Self.staleAfter(for: subject))
        else { return }
        start(refused.request)
    }

    private func finish(
        finalState: HikeActivityAttributes.ContentState?,
        dismissAfter: TimeInterval?
    ) {
        current = nil
        panelGeneration &+= 1
        heldResume?.cancel()
        heldResume = nil
        lastUpdateAt = nil
        lastRunStateFlipAt = nil
        lastRouteFlipAt = nil
        lastRefusalAt = nil
        pendingRefusal = nil
        enqueue { [presenter] in
            await presenter.end(
                finalState: finalState,
                dismissAfter: dismissAfter
            )
        }
    }

    // MARK: A held resume

    /// Holds `request` when it is a resume the flip floor refused, and offers
    /// it again once the floor lifts.
    ///
    /// The recorder publishes a resume at once, and a resume inside
    /// ``minimumFlipInterval`` of the pause before it is refused here, as
    /// every floored change is, for the next call to correct. A walk going
    /// again restarts the sensors, so that call is normally the next fix —
    /// but a hiker who resumed and stands where no fix is accepted offers
    /// none, and the panel stayed paused, its timer frozen, over a walk that
    /// was recording. Only the latest offer is held, and only while it is a
    /// resume: another refused offer replaces it, a refused pause drops it,
    /// and anything that lands, a start or an end cancels it.
    private func holdIfResume(
        _ request: HikeActivityRequest,
        over previous: HikeActivityAttributes.ContentState,
        now: Date
    ) {
        heldResume?.cancel()
        heldResume = nil
        guard request.state.runState == .running, previous.runState != .running,
              let flippedAt = lastRunStateFlipAt
        else { return }
        let remaining = max(0, Self.minimumFlipInterval - now.timeIntervalSince(flippedAt))
        heldResume = Task { [weak self, sleep] in
            guard (try? await sleep(remaining)) != nil, !Task.isCancelled, let self else { return }
            heldResume = nil
            update(request)
        }
    }

    // MARK: Ordering

    /// A bare `Task {}` on a `@MainActor` type, and deliberately: the work
    /// inside really is main-actor work — ``HikeActivityPresenting`` is
    /// main-actor isolated — so hopping off would only mean hopping straight
    /// back. See the concurrency notes in the repository instructions.
    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = pendingWork
        workSequence &+= 1
        let sequence = workSequence
        pendingWork = Task { [weak self] in
            await previous?.value
            await work()
            guard let self, workSequence == sequence else { return }
            pendingWork = nil
        }
    }

    /// Waits for everything queued so far. A test seam, and the reason the
    /// suites can assert on a stub without sleeping: ActivityKit's calls are
    /// `async`, so "the update landed" is only answerable by draining.
    func settle() async {
        await pendingWork?.value
    }
}

extension HikeLiveActivityController {
    /// Forgets a followed trail the system refused a panel, once that follow
    /// has ended: `hikeID`'s, or any trail's when it is `nil`. A refused
    /// recording is left alone, because it is still going.
    func forgetRefusedFollow(hikeID: UUID?) {
        guard let subject = refusedStart?.request.attributes.subject,
              !subject.isRecording,
              hikeID == nil || subject.hikeID == hikeID
        else { return }
        refusedStart = nil
    }
}
