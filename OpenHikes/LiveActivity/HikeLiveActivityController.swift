//
//  HikeLiveActivityController.swift
//  OpenHikes
//
//  Decides when a Live Activity starts, when it is worth an update, and when
//  it ends, for a recording and for a followed trail. The ActivityKit calls are
//  `SystemHikeActivityPresenter`'s, because no hosted test can make them
//  (*Settled decisions* in AGENTS.md).
//
//  A figure waits for ``HikeLiveActivityController/minimumUpdateInterval``. A
//  change in what the panel says waits for the shorter
//  ``HikeLiveActivityController/minimumFlipInterval``, on a clock of its own
//  kind, and one that stops the fixes waits for nothing, because no later fix
//  would offer it again.
//

import Foundation
import OpenHikesShared
import UIKit

/// One walk's activity, as the recorder or the trail tracker asks for it.
struct HikeActivityRequest {
    let attributes: HikeActivityAttributes
    let state: HikeActivityAttributes.ContentState

    /// The same request, with what the panel says about the last tap on one of
    /// its buttons. Added here, because whoever built the request does not know
    /// that a button was pressed.
    func carrying(_ refusal: HikeActivityControlRefusal?) -> Self {
        var state = state
        state.controlRefusal = refusal
        return Self(attributes: attributes, state: state)
    }
}

@MainActor
final class HikeLiveActivityController {
    /// The least time between two ordinary updates: about what a hiker takes to
    /// walk the 25 m an update has to be worth (`warrantsUpdate`).
    static let minimumUpdateInterval: TimeInterval = 20

    /// The least time between two status changes of one kind. The first is
    /// immediate. Without it GPS noise at the edge of the route flips the panel
    /// on every fix, as `BackgroundTrailTracker.statusFlipInterval` prevents for
    /// the widget.
    static let minimumFlipInterval: TimeInterval = 10

    /// How long after its last update a panel is stale. ActivityKit then moves
    /// it to `.stale` and sets `context.isStale`, and takes nothing down: a walk
    /// under way stops its clock and says since when it has not been updated
    /// (`HikeActivityPresentation`).
    ///
    /// A running recording is sent again before its ten minutes are over
    /// (``keepFresh(_:)``), so a stale one means that the app no longer runs. In
    /// the background a follow may hear of significant location changes alone,
    /// so half an hour without an update is ordinary.
    static let recordingStaleAfter: TimeInterval = 10 * 60
    /// How long before it would be stale a running recording is sent again.
    static let recordingRefreshLead: TimeInterval = 60
    static let followingStaleAfter: TimeInterval = SharedTrailSnapshot.positionMaximumAge

    /// How long a finished walk's final figures stay on the Lock Screen. A
    /// discarded recording gets `nil`, because it has no result to show.
    static let finishedDismissAfter: TimeInterval = 5 * 60

    private let presenter: any HikeActivityPresenting
    private let defaults: UserDefaults
    private let clock: @Sendable () -> Date
    /// Counts through a change of the wall clock, as the recorder's own does.
    private let uptime: @Sendable () -> ContinuousClock.Instant

    /// Where the app becoming active is observed: `.default`, or a suite's own.
    /// It covers the lifecycle half only, because the system posts
    /// `UserDefaults.didChangeNotification` on `NotificationCenter.default`.
    private let lifecycleCenter: NotificationCenter

    /// A panel and everything kept about it. One value, so that a panel that
    /// is replaced or ends takes all of it along, and the next one starts with
    /// none of it.
    private struct Panel {
        /// Tells a refused start whether its panel is still the one that is up.
        /// Not the subject: a walk can end and be asked for again before the
        /// first answer comes.
        let id = UUID()
        /// What it shows: the last state that was sent, never one that was
        /// held back, so that a change held back stays outstanding.
        var request: HikeActivityRequest
        /// When the state's `elapsedSeconds` was so.
        var clockReadAt: ContinuousClock.Instant
        var lastUpdateAt: Date
        /// When a change of run state, of on or off the route, and a refusal
        /// last landed. A clock each, because they come at very different
        /// rates, and on a shared one GPS noise would hold back a tap.
        var lastRunStateFlipAt: Date?
        var lastRouteFlipAt: Date?
        var lastRefusalAt: Date?
        /// What the panel says about the last button tap, carried onto every
        /// push until the run state changes.
        var pendingRefusal: HikeActivityControlRefusal?
    }

    /// What this process believes is on screen. A panel outlives its process, so
    /// after a relaunch this is empty while the panel is still up: `start` adopts
    /// one for a walk that goes on, and ``endUnowned(_:)`` ends one for a walk
    /// that does not.
    private var panel: Panel?
    /// The walk ActivityKit last refused to start, with what it asked to show,
    /// and when. It is asked for again at the update interval
    /// (``mayRequest(_:)``), and on coming to the front
    /// (``offerRefusedStart()``).
    private var refusedStart: (request: HikeActivityRequest, at: Date)?

    /// The framework calls, in the order they were asked for. ActivityKit's
    /// `update` and `end` are `async`, and two started apart can land in either
    /// order: an older state over a newer one, or an update after the `end`.
    private let presenterCalls = TaskChain()

    /// A resume the flip floor held back, until the floor lifts
    /// (``holdIfResume(_:on:now:)``). Anything that lands clears it, and so does
    /// the panel ending or being replaced, or a superseded resume would be
    /// offered.
    private var heldResume: Task<Void, Never>? {
        didSet { oldValue?.cancel() }
    }
    /// The next send of a running recording that has nothing new to show
    /// (``keepFresh(_:)``). Every push sets it again or clears it, and so does
    /// the panel ending or being replaced.
    private var refresh: Task<Void, Never>? {
        didSet { oldValue?.cancel() }
    }
    /// How a held resume waits for its floor, and a refresh for its moment. A
    /// suite hands in a wait it ends itself.
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    /// Both halves of ``isEnabled``, watched.
    private let preferenceObservation = PreferenceObservation()

    init(
        presenter: any HikeActivityPresenting,
        defaults: UserDefaults = .standard,
        clock: @escaping @Sendable () -> Date = { Date() },
        uptime: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        lifecycleCenter: NotificationCenter = .default,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.presenter = presenter
        self.defaults = defaults
        self.clock = clock
        self.uptime = uptime
        self.lifecycleCenter = lifecycleCenter
        self.sleep = sleep
        observePreferences()
    }

    /// Whether the hiker wants these at all: the app's own switch, and the
    /// system's per-app one, which the app can only read.
    var isEnabled: Bool {
        preferenceEnabled && presenter.areActivitiesEnabled
    }

    /// The app's own switch, read on every call, so that turning it off takes
    /// effect at once.
    var preferenceEnabled: Bool {
        defaults.isOn(.liveActivities)
    }

    /// The walk this process has on screen, if any.
    var activeSubject: HikeActivityAttributes.Subject? {
        panel?.request.attributes.subject
    }

    // MARK: Updates

    /// Starts, updates or ignores, as the request and the panel call for. Safe
    /// to call at fix rate.
    func update(_ request: HikeActivityRequest) {
        guard isEnabled else {
            // Not only when this process holds a panel: a killed launch can have
            // left one up.
            endAll()
            return
        }
        guard accepts(request.attributes.subject) else { return }
        guard var panel, panel.request.attributes.describesSameWalk(as: request.attributes) else {
            if mayRequest(request.attributes) { start(request) }
            return
        }
        let now = clock()
        guard let reason = updateReason(to: request.state, on: panel, now: now) else {
            holdIfResume(request, on: panel, now: now)
            return
        }
        // A later resume carries newer figures, and a pause undoes the one held.
        heldResume = nil
        switch reason {
        case .runStateChanged:
            panel.lastRunStateFlipAt = now
            // The recording has done what was asked of it, so an earlier refusal
            // is no longer true.
            panel.pendingRefusal = nil
        case .routeStatusChanged: panel.lastRouteFlipAt = now
        case .intervalElapsed: break
        }
        panel.lastUpdateAt = now
        // ActivityKit cannot deliver new attributes to a running activity, but
        // this process should not go on believing a renamed trail's old name.
        panel.request = request.carrying(panel.pendingRefusal)
        panel.clockReadAt = clockReadAt(in: request.state)
        self.panel = panel
        push(panel.request)
    }

    /// Says on the panel that a button could not do what it said, which is the
    /// only place a `LiveActivityIntent` can say anything
    /// (``HikeActivityControlRefusal``).
    ///
    /// Sent without waiting for a fix, on a floor of its own: a paused walk takes
    /// no fixes, so nothing later would carry the refusal, and a Resume refused
    /// just after a Pause must not wait out that Pause's flip. A refusal the
    /// panel already shows is not sent again, so a button tapped over and over
    /// costs nothing.
    ///
    /// Dropped when there is no panel, rather than kept for the next one, whose
    /// buttons nobody has pressed. A launch made to run the tap has its panel by
    /// now, because the coordinator settles recovery before it acts.
    func noteControlRefusal(_ refusal: HikeActivityControlRefusal) {
        guard isEnabled, let showing = panel?.request else { return }
        panel?.pendingRefusal = refusal
        guard showing.state.controlRefusal != refusal else { return }
        let now = clock()
        guard elapsed(since: panel?.lastRefusalAt, now: now, atLeast: Self.minimumFlipInterval)
        else { return }
        let request = showing.carrying(refusal)
        panel?.lastRefusalAt = now
        panel?.lastUpdateAt = now
        panel?.request = request
        push(request)
    }

    /// Sends what the panel now shows, after everything asked for before it.
    private func push(_ request: HikeActivityRequest) {
        keepFresh(request)
        presenterCalls.append { [presenter] in
            await presenter.update(
                request.state,
                staleAfter: Self.staleAfter(for: request.attributes.subject)
            )
        }
    }

    /// Ends the activity for `subject`, if that is the one running: a follow that
    /// ends under a recording must not take the recording's panel down.
    ///
    /// - Parameter finalState: what to leave on screen, or `nil` for nothing.
    ///   Never the last update instead, which can be an update interval old.
    func end(
        subject: HikeActivityAttributes.Subject,
        finalState: HikeActivityAttributes.ContentState? = nil,
        dismissAfter: TimeInterval? = nil
    ) {
        if refusedStart?.request.attributes.subject == subject { refusedStart = nil }
        guard activeSubject == subject else { return }
        finish(finalState: finalState, dismissAfter: dismissAfter)
    }

    /// Ends whatever is running, a panel this process never started included:
    /// the hiker has turned the feature off, or the store can no longer say what
    /// they are doing.
    ///
    /// Both kinds, though ``endUnowned(_:)`` elsewhere takes one, because here
    /// neither may stay. And both even when ``panel`` held one of them: a
    /// relaunch that starts one recording while another's panel is up has two on
    /// screen and a handle to one. ``panel`` is let go of first, because
    /// ``endUnowned(_:)`` passes over a walk this process holds.
    func endAll() {
        refusedStart = nil
        if panel != nil {
            finish(finalState: nil, dismissAfter: nil)
        }
        for kind in [HikeActivityKind.following, .recording] {
            endUnowned(kind)
        }
    }

    /// Takes down a panel of `kind` that this process did not put up.
    ///
    /// After a relaunch ``panel`` is empty while the last launch's panel is still
    /// on the Lock Screen, where `end` cannot reach it. One kind at a time,
    /// because a follow the last launch left is still a walk the hiker is on, and
    /// the tracker adopts it at its next matched fix. A walk of this process's
    /// own goes through `end`, which can leave a final panel.
    ///
    /// Not gated on ``isEnabled``: ``reconcileWithPreferences()`` runs when that
    /// is false.
    ///
    /// A refused start of `kind` is forgotten first. With no panel to its name,
    /// this is the only end it gets.
    func endUnowned(_ kind: HikeActivityKind) {
        if kind.matches(refusedStart?.request.attributes.subject) { refusedStart = nil }
        guard !kind.matches(activeSubject) else { return }
        presenterCalls.append { [presenter] in await presenter.endUnowned(kind) }
    }

    /// Takes everything down once either switch is off.
    ///
    /// Watched, and not only read at each update: a panel left by a killed launch
    /// has no walk behind it to bring one. It runs at every write to the defaults
    /// suite, so it has to stay cheap.
    func reconcileWithPreferences() {
        guard !isEnabled else { return }
        endAll()
    }

    /// Watches both halves of ``isEnabled``, each by the only means that reports
    /// it (``PreferenceObservation``).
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

    /// Whether `subject` may take the screen from whatever holds it: a recording
    /// always, a follow only from another follow. One of the places that hold
    /// the rule that a recording outranks a followed trail (*The app* in
    /// AGENTS.md).
    private func accepts(_ subject: HikeActivityAttributes.Subject) -> Bool {
        guard let active = activeSubject else { return true }
        if subject.isRecording { return true }
        return !active.isRecording
    }

    /// Why a state is worth an update. Each status change resets a floor of its
    /// own, and an ordinary update resets neither.
    private enum UpdateReason {
        case runStateChanged
        case routeStatusChanged
        case intervalElapsed
    }

    /// Whether entering `runState` stops the fixes that would offer it again.
    ///
    /// A change a floor refuses is dropped in silence, and only the next call,
    /// with the difference still outstanding, puts it right. A pause turns the
    /// location sensors off and a finished walk has none, so refusing either is
    /// for good: the panel would go on saying the walk is under way, with its
    /// clock ticking.
    ///
    /// A resume starts the sensors again, so it keeps its floor. A hiker standing
    /// still offers no fix, so a refused one is also held
    /// (``holdIfResume(_:on:now:)``).
    private static func stopsTheFixStream(
        _ runState: HikeActivityAttributes.ContentState.RunState
    ) -> Bool {
        switch runState {
        case .paused, .finished: true
        case .running: false
        }
    }

    /// Two floors, each on its own clock, and the escape above.
    ///
    /// The resume keeps its floor so that Pause and Resume tapped in turn cannot
    /// spend the budget: `NSSupportsLiveActivitiesFrequentUpdates` is deliberately
    /// absent. Only a change is sent, so the two strictly alternate, and a floor
    /// under one of them bounds both.
    private func updateReason(
        to state: HikeActivityAttributes.ContentState,
        on panel: Panel,
        now: Date
    ) -> UpdateReason? {
        let previous = panel.request.state
        if state.runState != previous.runState,
           Self.stopsTheFixStream(state.runState)
               || elapsed(since: panel.lastRunStateFlipAt, now: now, atLeast: Self.minimumFlipInterval) {
            return .runStateChanged
        }
        if (state.offRouteMeters == nil) != (previous.offRouteMeters == nil),
           elapsed(since: panel.lastRouteFlipAt, now: now, atLeast: Self.minimumFlipInterval) {
            return .routeStatusChanged
        }
        guard elapsed(since: panel.lastUpdateAt, now: now, atLeast: Self.minimumUpdateInterval),
              state.warrantsUpdate(comparedTo: previous)
        else { return nil }
        return .intervalElapsed
    }

    /// Whether `interval` has passed since `date`, and yes when there is none:
    /// the first flip and the first update are free.
    private func elapsed(
        since date: Date?,
        now: Date,
        atLeast interval: TimeInterval
    ) -> Bool {
        date.map { now.timeIntervalSince($0) >= interval } ?? true
    }

    // MARK: Transitions

    private func start(_ request: HikeActivityRequest) {
        let replacesPanel = panel != nil
        let started = Panel(request: request, clockReadAt: clockReadAt(in: request.state), lastUpdateAt: clock())
        panel = started
        heldResume = nil
        keepFresh(request)
        presenterCalls.append { [weak self, presenter] in
            // Ended first and awaited: the system can show two activities at once,
            // and a recording has to replace a follow, not join it.
            if replacesPanel {
                await presenter.end(finalState: nil, dismissAfter: nil)
            }
            // The panel replaced can also be a follow's that an earlier launch
            // left. This walk's own stays, for the start below to adopt.
            await presenter.endUnowned(
                request.attributes.subject.hikeID.map(HikeActivityKind.followingOther) ?? .following
            )
            let isRunning = await presenter.start(
                request.attributes,
                state: request.state,
                staleAfter: Self.staleAfter(for: request.attributes.subject)
            )
            if isRunning {
                self?.refusedStart = nil
            } else {
                self?.startRefused(request, panelID: started.id)
            }
        }
    }

    /// Forgets a panel the system would not put up, so that the walk asks again.
    /// Left in ``panel``, it would take every later figure to an `update` with
    /// nothing to address.
    ///
    /// The system refuses a request made in the background, which is what
    /// starting a recording from Siri or Control Center on a locked phone makes.
    ///
    /// Only while ``panel`` is still the refused start's own: a start or an end
    /// queued behind it has moved on, and owns what is there.
    private func startRefused(_ request: HikeActivityRequest, panelID: UUID) {
        guard panel?.id == panelID else { return }
        refusedStart = (request, clock())
        panel = nil
        heldResume = nil
        refresh = nil
    }

    /// Whether a walk with nothing on screen may ask for a panel now: always,
    /// unless the system refused this same walk within
    /// ``minimumUpdateInterval``.
    private func mayRequest(_ attributes: HikeActivityAttributes) -> Bool {
        guard let refusedStart, refusedStart.request.attributes.describesSameWalk(as: attributes) else {
            return true
        }
        return elapsed(since: refusedStart.at, now: clock(), atLeast: Self.minimumUpdateInterval)
    }

    /// Asks again, on coming to the front, for the walk the system refused: the
    /// request is no longer one from the background. The walk's next update is
    /// not enough to wait for, because a followed trail sends none while the
    /// hiker stands still or is off the line.
    ///
    /// Not once the refused panel would itself be stale, nor over a panel that
    /// has taken the screen since. A walk that has ended is not here: every end
    /// forgets its refusal, a follow's through ``forgetRefusedFollow(hikeID:)``.
    private func offerRefusedStart() {
        guard let refused = refusedStart else { return }
        refusedStart = nil
        let subject = refused.request.attributes.subject
        guard panel == nil, isEnabled,
              !elapsed(since: refused.at, now: clock(), atLeast: Self.staleAfter(for: subject))
        else { return }
        start(refused.request)
    }

    private func finish(
        finalState: HikeActivityAttributes.ContentState?,
        dismissAfter: TimeInterval?
    ) {
        panel = nil
        heldResume = nil
        refresh = nil
        presenterCalls.append { [presenter] in
            await presenter.end(
                finalState: finalState,
                dismissAfter: dismissAfter
            )
        }
    }

    // MARK: A held resume

    /// Holds `request` when it is a resume the flip floor refused, and offers it
    /// again once the floor lifts.
    ///
    /// The next fix would normally offer it, but a hiker standing where no fix is
    /// accepted offers none, and the panel would stay paused over a walk that is
    /// being recorded. Only the latest offer is held: another refused offer
    /// replaces it, and anything that lands, a start or an end cancels it.
    private func holdIfResume(
        _ request: HikeActivityRequest,
        on panel: Panel,
        now: Date
    ) {
        heldResume = nil
        guard request.state.runState == .running, panel.request.state.runState != .running,
              let flippedAt = panel.lastRunStateFlipAt
        else { return }
        let remaining = max(0, Self.minimumFlipInterval - now.timeIntervalSince(flippedAt))
        heldResume = Task { [weak self, sleep] in
            guard (try? await sleep(remaining)) != nil, !Task.isCancelled, let self else { return }
            // Cancels this very task, which `update(_:)` cannot notice: it never
            // suspends, and what it queues runs in a task of its own.
            heldResume = nil
            update(request)
        }
    }

    // MARK: A recording with nothing new to show

    /// Sends `request` again shortly before it would be stale, if it is a running
    /// recording's.
    ///
    /// A hiker who rests gives no update a reason, and the panel would say that it
    /// has not been updated, over a recording that goes on. The app is running to
    /// send it, because the recording's location feed keeps it so. Once the app is
    /// gone this task is too, and the panel goes stale as it should.
    ///
    /// Counted from `updatedAt`, as the system's stale date is.
    private func keepFresh(_ request: HikeActivityRequest) {
        refresh = nil
        guard request.attributes.subject.isRecording, request.state.runState == .running else { return }
        let due = request.state.updatedAt
            .addingTimeInterval(Self.recordingStaleAfter - Self.recordingRefreshLead)
        let delay = max(0, due.timeIntervalSince(clock()))
        refresh = Task { [weak self, sleep] in
            guard !Task.isCancelled, (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
            self?.sendAgain()
        }
    }

    /// Sends what the panel shows as of now, its clock moved on by the time that
    /// has passed. Not by the dates: a corrected wall clock has moved the panel's,
    /// and not the recording's.
    private func sendAgain() {
        guard var panel else { return }
        let now = clock()
        let instant = uptime()
        var state = panel.request.state
        state.elapsedSeconds += (instant - panel.clockReadAt) / .seconds(1)
        state.updatedAt = now
        panel.clockReadAt = instant
        panel.request = HikeActivityRequest(attributes: panel.request.attributes, state: state)
        panel.lastUpdateAt = now
        self.panel = panel
        push(panel.request)
    }

    /// A start the system refused can be asked for again minutes after its state
    /// was made.
    private func clockReadAt(in state: HikeActivityAttributes.ContentState) -> ContinuousClock.Instant {
        uptime() - .seconds(max(0, clock().timeIntervalSince(state.updatedAt)))
    }

    // MARK: Ordering

    /// Waits for everything queued so far, so that a suite can assert on a stub
    /// without sleeping.
    func settle() async {
        await presenterCalls.settle()
    }
}

extension HikeLiveActivityController {
    private static func staleAfter(
        for subject: HikeActivityAttributes.Subject
    ) -> TimeInterval {
        subject.isRecording ? recordingStaleAfter : followingStaleAfter
    }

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
