//
//  WatchModel.swift
//  OpenHikesWatch
//
//  The composition root: one object built at launch and injected through the
//  environment, which owns the link, the store, the recorder and the trail
//  being followed.
//
//  It never reads the figures that change per fix. Those are on
//  ``WatchRecordingStats`` and ``WatchFollowState``, which only leaf views
//  read, so a GPS fix does not re-run the hierarchy.
//
//  The queue of finished walks is drained from here, whatever is on screen:
//  when the session activates, when the phone comes back into range, when the
//  app comes to the front, which covers a phone that refused a walk and then
//  stayed in range, and when the recorder lets go of a walk it held back
//  (``WatchQueueHold``). The run at launch is only for the count, because
//  nothing can go before activation.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesShared
import os

@MainActor
@Observable
final class WatchModel {
    nonisolated private static let logger = Logger(subsystem: "OpenHikesWatch", category: "Model")

    /// The hiker's trails, as the phone last sent them.
    private(set) var library: WatchLibraryDigest
    private(set) var trail: WatchTrailPackage?
    /// How many finished walks are still waiting for the phone. Zero until the
    /// first drain has asked the queue.
    private(set) var queuedWalkCount = 0
    /// What the phone's recorder is doing, or `nil` when this watch has not
    /// been told, which the screen words differently from idle.
    private(set) var phoneRecording: WatchPhoneRecording?
    private(set) var commandRefusal: String?
    /// Set while a button is waiting for the phone to answer, so the screen can
    /// disable it.
    private(set) var pendingCommand: WatchRecordingCommand.Action?

    let link = PhoneLink()
    let recorder: WatchRecorder
    /// Where the hiker is on ``trail``. Nothing above a leaf view reads a
    /// property on it.
    let follow = WatchFollowState()
    /// The junction warning just tapped, for the banner over every screen.
    let junctionCue = WatchJunctionCue()

    @ObservationIgnored private let store: WatchStore
    /// Rebuilt whenever ``trail`` changes, and `nil` when there is none.
    @ObservationIgnored private var tracker: WatchRouteTracker?
    /// When to tap for the junctions on ``trail``, rebuilt with ``tracker``.
    @ObservationIgnored private var junctions: JunctionAnnouncer?
    @ObservationIgnored private var selection = WatchTrailSelection()
    @ObservationIgnored private var followClaim = WatchFollowClaim()
    /// Whether ``start()`` has run. `false` on a seeded launch, whose queue
    /// count is the fixture's and must not be recounted from disk.
    @ObservationIgnored private var isStarted = false
    /// The queue as last applied to ``queuedWalkCount``, so an answer that
    /// resumes after a later one cannot put the count back.
    @ObservationIgnored private var queuedWalks: WatchQueuedWalks?
    /// The press waiting on the phone. ``applyCommandWait()`` copies its two
    /// halves to ``pendingCommand`` and ``commandRefusal``, which the screen
    /// reads.
    @ObservationIgnored private var commandWait = WatchCommandWait()

    init(store: WatchStore = WatchStore()) {
        self.store = store
        recorder = WatchRecorder(store: store)
        library = store.loadLibrary()
        trail = store.loadTrail()
        if let trail { track(trail) }
        recorder.onFix = { [weak self] location in self?.advanceFollow(with: location) }
        recorder.onWalkQueued = { [weak self] walk, queued in self?.walkQueued(walk, queued: queued) }
        recorder.onRecordingEnded = { [weak self] whilePaused in self?.recordingEnded(whilePaused: whilePaused) }
        // As a Resume does: the hiker may have been carried somewhere else.
        recorder.onAutoResume = { [weak self] in
            self?.forgetPosition()
        }
        recorder.onQueueReleased = { [weak self] in self?.queueReleased() }
        recorder.setAutoPauseEnabled(library.isAutoPauseOn)
    }

    #if DEBUG
    /// Puts this watch in the state a `--ui-test-*` launch asked for.
    ///
    /// Instead of ``start()``, not before it: activating the link on a
    /// simulator with no paired phone sets ``PhoneLink/isCompanionInstalled``
    /// to `false`, which the empty-state copy branches on.
    func applySeededFixture() {
        let fixture = SeededWatchFixture(configuration: WatchLaunchEnvironment.configuration)
        library = fixture.library
        trail = fixture.trail
        queuedWalkCount = fixture.queuedWalkCount
        phoneRecording = fixture.phoneRecording
        if let trail { track(trail) }
        if let position = fixture.position { follow.update(position) }
        if let recording = fixture.recording {
            recorder.applySeededRecording(recording.phase, stats: recording.stats)
        }
        recorder.stats.update(
            heartRateBPM: fixture.heartRateBPM,
            sampledAt: fixture.heartRateBPM == nil ? nil : .now
        )
    }
    #endif

    /// Starts the link and counts whatever is already waiting. The session is
    /// still activating when this returns, so what neither can send yet goes
    /// when ``PhoneDelivery/activated(isReachable:)`` arrives.
    func start() {
        isStarted = true
        link.activate { [weak self] delivery in self?.apply(delivery) }
        drainQueue()
        askForLibraryIfEmpty()
    }

    /// The app came to the front. A phone that refused a walk and never left
    /// range sends no reachability change, and a session that failed to
    /// activate is tried again nowhere else.
    func cameToFront() {
        askForLibraryIfEmpty()
        recorder.checkJournalAgain()
        guard isStarted else { return }
        link.retryActivation()
        drainQueue()
    }

    /// Asks the phone for the library, but only when there is nothing to show.
    ///
    /// The phone pushes it as an application context, which misses one case: a
    /// watch app installed while the phone app was already running has no
    /// context waiting and no change coming.
    func askForLibraryIfEmpty() {
        guard library.hikes.isEmpty else { return }
        link.requestLibrary()
    }

    // MARK: Trails

    /// Asks the phone for a trail, and shows the copy already on the watch.
    ///
    /// Asked even for the trail held, because the route may have been edited on
    /// the phone since. The request names the revision held, so the phone
    /// answers only if it has changed. A trail the hiker sent is taken first,
    /// so out of range it is drawn at once.
    func selectTrail(_ hikeID: UUID) {
        if let kept = store.loadSentTrail(hikeID), WatchSentTrailShelf.takes(kept, over: trail) {
            take(kept)
        }
        let request = selection.select(hikeID, holding: trail)
        if trail?.hikeID != hikeID { follow.clear() }
        link.requestTrail(request)
    }

    /// A trail screen came on screen and claims the live position feed.
    ///
    /// - Parameters:
    ///   - hikeID: the trail the screen shows.
    ///   - screen: the screen claiming, the same when it leaves.
    func startFollowing(_ hikeID: UUID, for screen: UUID) {
        let recording = recorder.phase.isActive
        applyToReceiver(
            followClaim.screenAppeared(screen, asking: hikeID, holding: trail?.followableHikeID, recording: recording)
        )
    }

    /// A trail screen left, and its claim goes with it.
    func stopFollowing(for screen: UUID) {
        applyToReceiver(followClaim.screenLeft(screen, recording: recorder.phase.isActive))
    }

    /// The app left the screen or came back to it, which a map still pushed
    /// does not hear.
    func sceneMoved(onScreen: Bool) {
        let recording = recorder.phase.isActive
        applyToReceiver(
            onScreen
                ? followClaim.appReturned(holding: trail?.followableHikeID, recording: recording)
                : followClaim.appLeftScreen(recording: recording)
        )
    }

    private func applyToReceiver(_ change: WatchFollowClaim.FeedChange) {
        #if DEBUG
        // A seeded launch already has its position, and the receiver would
        // overwrite it with wherever the simulator stands. Here rather than in
        // ``startFollowing(_:for:)``, so that nothing else starts it either.
        if WatchLaunchEnvironment.configuration.isUITesting { return }
        #endif
        switch change {
        case .start:
            recorder.startFollowingFeed()
        case .restart:
            // Kept, the last position would hold the first fix to the ground
            // around it, which on an out-and-back can be the wrong leg.
            forgetPosition()
            recorder.startFollowingFeed()
        case .stop:
            recorder.stopFollowingFeed()
        case .unchanged:
            break
        }
    }

    private func advanceFollow(with location: CLLocation) {
        guard tracker?.isUsable == true,
              let position = tracker?.advance(
                  latitude: location.coordinate.latitude,
                  longitude: location.coordinate.longitude,
                  // Core Location reports a negative course when it cannot say.
                  // Passed through, it would point a hiker standing still due
                  // north and mislead the out-and-back tie-break.
                  courseDegrees: location.course >= 0 ? location.course : nil
              )
        else { return }
        follow.update(position)
        // Only for a trail the hiker is following, rather than the last one
        // opened.
        let recordingAlong = recorder.phase.isActive ? recorder.trailHikeID : nil
        guard library.isJunctionWarningsOn,
              followClaim.follows(trail?.hikeID, recordingAlong: recordingAlong),
              let cue = junctions?.advance(to: position.distanceAlongRouteMeters, isOnTrail: position.isOnTrail)
        else { return }
        junctionCue.show(cue)
    }

    /// Matches fixes against `trail`, and taps for its junctions.
    private func track(_ trail: WatchTrailPackage) {
        tracker = WatchRouteTracker(trail)
        junctions = JunctionAnnouncer(junctions: trail.junctions)
        junctionCue.clear()
    }

    /// Lets go of where the hiker was, for a hiker who may have been carried
    /// somewhere since.
    private func forgetPosition() {
        tracker?.forgetPosition()
        junctions?.forgetPosition()
        follow.clear()
    }

    // MARK: The phone's recording

    /// Whether the phone is recording, as far as this watch has been told. It
    /// keeps the watch from starting a recording of its own, which would leave
    /// two hikes for one walk. The guard is on this side because the phone is
    /// never told of a watch recording.
    var isPhoneRecording: Bool { phoneRecording?.isActive == true }

    func command(_ action: WatchRecordingCommand.Action) {
        guard let command = commandWait.press(action) else { return }
        applyCommandWait()
        link.send(command)
    }

    func acknowledgeRefusal() {
        commandWait.acknowledgeRefusal()
        applyCommandWait()
    }

    /// Copies the wait to the two properties the screen reads. Each is
    /// `Equatable`, so writing the value already held invalidates nothing.
    private func applyCommandWait() {
        pendingCommand = commandWait.pendingAction
        commandRefusal = commandWait.refusal
    }

    // MARK: Recording on this watch

    /// Starts a recording, named after the trail being followed when there is
    /// one.
    func startRecording(alongTrail: Bool) async {
        // Refused as well as hidden: a reading can land between the tap and
        // this call.
        guard !isPhoneRecording else { return }
        let along = alongTrail ? trail : nil
        await recorder.start(trailHikeID: along?.hikeID, title: along?.title)
    }

    /// Resumes, and lets go of the last position: a hiker can have moved
    /// further during a pause than
    /// ``WatchRouteTracker/continuityWindowMeters``, and the first fix would
    /// read as off the trail.
    func resumeRecording() {
        recorder.resume()
        forgetPosition()
    }

    /// A recording ended and took the receiver down with it, whether the hiker
    /// pressed Stop or a workout session failed. The recorder's hook, because a
    /// failed session ends a recording with no Stop pressed.
    private func recordingEnded(whilePaused: Bool) {
        // A map still asking gets the receiver back, or its figures would
        // freeze where the recording ended.
        applyToReceiver(
            followClaim.recordingStopped(holding: trail?.followableHikeID, whilePaused: whilePaused)
        )
    }

    /// Carries on recording an interrupted walk. Refused while the phone is
    /// recording, as ``startRecording(alongTrail:)`` is.
    func continueInterruptedRecording() async {
        guard !isPhoneRecording else { return }
        await recorder.continueInterrupted()
        // As ``resumeRecording()`` does: a recording interrupted in this process
        // left the position it ended at.
        if recorder.phase.isActive { forgetPosition() }
    }

    /// Offers a walk the recorder has just put on the disk queue. At once
    /// rather than by a drain, which reads the walk back first: with its
    /// workout session over, the app can be suspended by then.
    private func walkQueued(_ walk: WatchRecordedWalk, queued: WatchQueuedWalks) {
        apply(queued)
        if let file = queued.written { link.send(walk.sessionID, file: file) }
    }

    /// The recorder let go of a walk the drain left unsent. Drained now,
    /// because a phone that stayed in range sends no reachability change. Not
    /// before ``start()``, or a seeded launch's count would be recounted from
    /// disk.
    private func queueReleased() {
        guard isStarted else { return }
        drainQueue()
    }

    // MARK: The link

    private func apply(_ delivery: PhoneDelivery) {
        switch delivery {
        case .library(let digest):
            apply(library: digest)
        case .trail(let package):
            // An answer to a request the hiker has moved on from would put
            // another trail under the open screen and leave it waiting for
            // good.
            guard selection.accepts(package, replacing: trail) else {
                Self.logger.debug("Dropped a trail package that arrived after a newer selection or revision")
                return
            }
            take(package)
            refreshSentCopy(with: package)
        case .sentTrail(let package):
            keepSent(package)
        case .walkKept(let sessionID):
            Task { [weak self, store] in
                let queued = await store.walks.remove(sessionID)
                // Forgotten only once the file is gone, so a drain in between
                // still finds the walk crossing rather than due again.
                self?.link.forget(sessionID)
                self?.apply(queued)
            }
        case .phoneRecording(let recording):
            apply(recording)
        case .commandAnswer(let answer):
            // Only the answer to the press still waiting frees the buttons or
            // says anything to the hiker.
            if commandWait.receive(answer) { applyCommandWait() }
            // The reading follows its own freshness rule, whichever press it
            // answers. A command the watch could not deliver says nothing about
            // the phone's recorder, so ``isPhoneRecording`` goes on guarding.
            phoneRecording = answer.reading(holding: phoneRecording)
        case .activated(let isReachable):
            linkActivated(isReachable: isReachable)
        case .reachabilityChanged(let isReachable):
            reachabilityChanged(to: isReachable)
        }
    }

    /// The first moment a walk can go. A launch out of range depends on this
    /// drain: a transfer queued now crosses by itself when the phone is back. A
    /// sent trail still missing is asked for here, since no library may come.
    private func linkActivated(isReachable: Bool) {
        drainQueue()
        askForSentTrails(replacing: nil)
        if !isReachable { phoneLost() }
    }

    private func reachabilityChanged(to isReachable: Bool) {
        guard isReachable else {
            phoneLost()
            return
        }
        askForLibraryIfEmpty()
        drainQueue()
    }

    /// Out of range is not idle, and the last reading is not current: its
    /// stopwatch would run on for a phone that may have stopped.
    private func phoneLost() {
        phoneRecording = nil
        commandWait.phoneLost()
        applyCommandWait()
    }

    private func apply(_ recording: WatchPhoneRecording) {
        phoneRecording = recording.reading(holding: phoneRecording)
    }

    /// Offers every queued walk again, bar the ones ``PhoneLink`` holds back as
    /// still crossing or not yet due a retry, and the ones the recorder holds
    /// back as its own. Sending a walk the phone already has is safe, because
    /// its import is keyed on `sessionID`.
    private func drainQueue() {
        Task { [weak self] in await self?.drain() }
    }

    private func drain() async {
        let queued = await store.walks.pending()
        apply(queued)
        guard !queued.isEmpty else { return }
        var isAnyUnread = false
        var offered = 0
        for sessionID in queued.sessionIDs where !recorder.queueHold.holds(sessionID) && link.isDue(sessionID) {
            // Asked for only when the link will take it: the queue reads the
            // whole recording first.
            guard let file = await store.walks.file(of: sessionID) else {
                isAnyUnread = true
                continue
            }
            // Asked again once the walk is read, because Continue can take its
            // session while the read is under way.
            guard !recorder.queueHold.holds(sessionID) else { continue }
            if link.send(sessionID, file: file) { offered += 1 }
        }
        if offered > 0 {
            Self.logger.debug(
                "Offered \(offered, privacy: .public) of \(queued.count, privacy: .public) queued walk(s) to the phone"
            )
        }
        // A walk that does not decode leaves the queue's count: see
        // ``WatchWalkQueue/walk(_:)``.
        if isAnyUnread { apply(await store.walks.pending()) }
    }

    private func apply(_ queued: WatchQueuedWalks) {
        guard queued.isNewer(than: queuedWalks) else { return }
        queuedWalks = queued
        queuedWalkCount = queued.count
    }
}

// MARK: - Trails arriving

/// In the class's own file, so it reaches the class's private state, and an
/// extension so that the class's body stays the length the lint holds it to.
extension WatchModel {
    private func apply(library digest: WatchLibraryDigest) {
        // Transfers can cross out of order, and an older list would lose a
        // trail saved since.
        guard digest.sentAt >= library.sentAt else { return }
        let previous = library
        library = digest
        store.save(digest)
        recorder.setAutoPauseEnabled(digest.isAutoPauseOn)
        if !digest.isJunctionWarningsOn { junctionCue.clear() }
        // The trail held may be what changed. Nothing comes back unless it did.
        if let hikeID = selection.refreshTarget(holding: trail, in: digest) {
            link.requestTrail(selection.refresh(hikeID, holding: trail))
        }
        letGoOfSentTrails(under: digest)
        askForSentTrails(replacing: previous)
    }

    /// Asks the phone for each trail the library lists as sent that this watch
    /// lacks. `previous` is `nil` at an activation, which asks only for what is
    /// missing.
    private func askForSentTrails(replacing previous: WatchLibraryDigest?) {
        let hikeIDs = WatchSentTrailShelf.trailsToAsk(
            under: library,
            replacing: previous,
            keeping: store.sentTrailIDs()
        )
        guard !hikeIDs.isEmpty else { return }
        link.requestSentTrails(WatchSentTrailRequest(hikeIDs: hikeIDs, librarySentAt: library.sentAt))
    }

    /// Makes `package` the trail drawn, matched against and kept on disk.
    private func take(_ package: WatchTrailPackage) {
        selection.took(package)
        trail = package
        track(package)
        follow.clear()
        store.save(package)
        // The screen that asked for this trail may have opened with nothing to
        // match against, and be waiting for its feed.
        applyToReceiver(
            followClaim.trailArrived(holding: trail?.followableHikeID, recording: recorder.phase.isActive)
        )
    }

    /// Keeps a trail the hiker sent from the phone, unless a library sent since
    /// has taken it off. Drawn at once only when the hiker is waiting on it
    /// here, so a send never swaps the trail under a map in use.
    private func keepSent(_ package: WatchTrailPackage) {
        guard WatchSentTrailShelf.keeps(package.hikeID, sentAt: package.sentAt, under: library),
              let copy = WatchSentTrailShelf.copy(
                  keeping: package,
                  kept: store.loadSentTrail(package.hikeID),
                  held: trail
              )
        else {
            Self.logger.debug("Dropped a sent trail the library has taken off, or an older read of one kept")
            return
        }
        store.saveSent(copy)
        if selection.takesSent(package, replacing: trail) { take(package) }
    }

    /// An answer for a trail kept or listed as sent replaces the copy kept, so
    /// the trail opened out of range is the route as last edited.
    private func refreshSentCopy(with package: WatchTrailPackage) {
        guard WatchSentTrailShelf.keeps(
            answer: package,
            kept: store.loadSentTrail(package.hikeID),
            under: library
        ) else { return }
        store.saveSent(package)
    }

    /// Lets go of every sent trail `digest` no longer lists, unless it was sent
    /// after `digest` left the phone.
    private func letGoOfSentTrails(under digest: WatchLibraryDigest) {
        for hikeID in store.sentTrailIDs() where !digest.isSent(hikeID) {
            if let kept = store.loadSentTrail(hikeID),
               WatchSentTrailShelf.keeps(hikeID, sentAt: kept.sentAt, under: digest) {
                continue
            }
            store.removeSentTrail(hikeID)
        }
    }
}
