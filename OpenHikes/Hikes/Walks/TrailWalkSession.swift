//
//  TrailWalkSession.swift
//  OpenHikes
//
//  The walk in progress: the one place a walk is started, fed, paused, ended
//  and written down. It outlives the screen that started it.
//
//  One `@Observable` type read by leaves, its properties split by rate:
//  `TrailWalkIsolationTests` keeps a fix-rate write from reaching a body that
//  only wanted the phase. The record is `@ObservationIgnored`, and is written
//  to the sidecar at milestones and at the widget feed's cadence, never per
//  fix.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

/// That a walk started without being asked to, and on which trail. The title
/// is taken at the start, so the pill reads nothing of the hike.
struct TrailWalkStartNotice: Equatable {
    let hikeID: UUID
    let title: String
}

@MainActor
@Observable
final class TrailWalkSession {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailWalk")

    // MARK: Coarse — changes on a tap

    private(set) var walkedHikeID: UUID?
    private(set) var phase: TrailWalkPhase?
    /// The walk that just ended with a row to show, for the screen that pushes
    /// its summary. Cleared by the next start.
    private(set) var lastEndedWalk: HikeWalk?
    /// A walk a matched fix just started. A walk adopted at launch was already
    /// announced and sets none.
    private(set) var startNotice: TrailWalkStartNotice?
    /// Asked and withdrawn in `TrailWalkSession+OffTrail.swift`, which is
    /// another file and so cannot have this `private(set)`.
    var offTrailQuestion: OffTrailQuestion?

    // MARK: Fine — changes per matched fix

    private(set) var coveredFraction: Double = 0
    /// How far the walk has left, to the end it is going for: see
    /// ``metersLeft(of:)``.
    private(set) var metersLeft: Double = 0

    // MARK: Storage

    @ObservationIgnored private(set) var record: TrailWalkRecord?
    @ObservationIgnored private(set) var walkedHike: Hike?
    /// For the time left. A walk adopted at launch has none until the detail's
    /// follow loop hands one in.
    @ObservationIgnored private(set) var walkedProfile: RouteProfile?
    @ObservationIgnored var lineLooks = WalkedLineLooks()
    @ObservationIgnored var adoptedState: HikeLocalState?
    @ObservationIgnored var adoption = UUID()
    @ObservationIgnored var hikeWatch = WalkedHikeWatch()
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored let tracker: BackgroundTrailTracker?
    @ObservationIgnored let clock: @Sendable () -> Date
    /// Which hike is the recorder's active draft. A closure, because the
    /// recorder is the one authority on that.
    @ObservationIgnored private let activeRecordingHikeID: () -> UUID?
    /// Whether a recording is under way at all. Not inferred from the draft: a
    /// Start waiting on a permission prompt, and a recovery reading its journal
    /// back, are recordings with no draft yet.
    @ObservationIgnored var hasActiveRecording: () -> Bool = { false }
    /// Told whenever a walk is taken up, so the recorder lets go of the walk a
    /// failed *Record Instead* left for a retry: see
    /// ``HikeRecorder/unclaimedSeed``.
    @ObservationIgnored var walkDidStart: () -> Void = { /* nothing to tell */ }
    /// Told when a walk ends as a row the store has kept, whatever ended it.
    @ObservationIgnored var walkWasKept: (HikeWalk) -> Void = { _ in /* nothing to tell */ }
    /// The same instance the recorder holds, or the rule that a recording
    /// outranks a followed trail could not be kept.
    @ObservationIgnored let reminders: MovementReminderController?
    @ObservationIgnored private let commit: (ModelContext) throws -> Void
    /// The light where the hiker last matched on this walk, on the day the
    /// `Date` falls in, for the after-dark warning. Not the weather badge's:
    /// browsing another trail moves that.
    @ObservationIgnored let daylight: (UUID, CLLocationCoordinate2D?, Date) -> WeatherDaylight?
    @ObservationIgnored private var lastPersistedAt: Date?
    @ObservationIgnored private var lastPersistenceAttemptAt: Date?
    /// Capped at two: the first failure gets one prompt retry, then attempts
    /// wait for the regular cadence until a write succeeds.
    @ObservationIgnored private var persistenceFailures = 0
    /// The hikes whose walk was ended here, or whose recording was just saved,
    /// each held until the hiker leaves its route or turns following on again.
    ///
    /// Without it the next on-route fix finds no record and starts a fresh
    /// walk. A set, because one hold does not replace another.
    @ObservationIgnored private var endedHikeIDs: Set<UUID> = []
    /// The walk a matched fix has proposed and movement not yet confirmed.
    @ObservationIgnored private var pendingStart: ProposedWalk?
    /// How the launch's restore finds the open walk, and then its hike. A suite
    /// replaces either with one that throws, because nothing makes a
    /// `ModelContext` throw on demand.
    @ObservationIgnored var fetchLocalStates: (ModelContext) throws -> [HikeLocalState] = { context in
        try context.fetch(FetchDescriptor<HikeLocalState>())
    }
    @ObservationIgnored var fetchWalkedHike: (ModelContext, UUID) throws -> Hike? = TrailWalkSession.fetchHike(in:id:)
    /// Whether the launch's restore is still to be done, because a read it
    /// needed threw or a recording outranked the walk: see
    /// ``settleOwedLaunchRestore()``.
    @ObservationIgnored var owesLaunchRestore = false

    init(
        context: ModelContext,
        tracker: BackgroundTrailTracker? = nil,
        reminders: MovementReminderController? = nil,
        clock: @escaping @Sendable () -> Date = { Date() },
        activeRecordingHikeID: @escaping () -> UUID? = { nil },
        daylight: @escaping (UUID, CLLocationCoordinate2D?, Date) -> WeatherDaylight? = { _, _, _ in nil },
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) {
        self.context = context
        self.tracker = tracker
        self.reminders = reminders
        self.clock = clock
        commit = save
        self.activeRecordingHikeID = activeRecordingHikeID
        self.daylight = daylight
        tracker?.walkSession = self
        listenForOffTrailQuestion()
        reminders?.darkWarningWasGiven = { [weak self] in self?.keepDarkWarning() }
    }

    // MARK: Questions

    func isWalking(_ hikeID: UUID) -> Bool { walkedHikeID == hikeID }

    /// Whether a recording is under way. A hiker walks a trail or records one,
    /// never both, so while this is true nothing starts a walk.
    var isRecording: Bool { hasActiveRecording() || activeRecordingHikeID() != nil }

    /// The walked hike's name as it is now. ``walkedHikeID`` is read first,
    /// because ``walkedHike`` is not observed. A hike deleted during the walk
    /// still answers, since neither column of a name is a decoded one
    /// (``Hike/resolveDecodedColumns()``), and the question that ends its walk
    /// has to name it.
    var walkedHikeTitle: String {
        guard walkedHikeID != nil, let walkedHike else { return "" }
        let name = walkedHike.displayTitle
        // An import can leave a hike without one.
        return name.isEmpty ? String(localized: "Hike") : name
    }

    var walkUnderWayTitle: String? { walkedHikeID == nil ? nil : walkedHikeTitle }

    /// Whether the feeds should publish a fix for `hikeID`. Not while its walk
    /// is paused: a moving dot would contradict the widget.
    func publishes(hikeID: UUID) -> Bool {
        guard let record, record.hikeID == hikeID else { return true }
        return record.phase == .following
    }

    /// Whether the walk along `hikeID` was ended here and nothing has yet said
    /// the hiker means to walk it again.
    ///
    /// An End leaves its closing figures on the Lock Screen, and the fixes that
    /// keep arriving carry no walk. A feed that does not ask this puts a second
    /// panel beside that result.
    ///
    /// Always so for a hike found deleted: its screen can still be up.
    func hasEndedWalk(hikeID: UUID) -> Bool {
        endedHikeIDs.contains(hikeID) || hikeWatch.goneHikeIDs.contains(hikeID)
    }

    func payload(for hikeID: UUID) -> SharedTrailSnapshot.Walk? {
        guard let record, record.hikeID == hikeID else { return nil }
        let now = clock()
        return withWayAhead(Self.payload(for: record, at: now, secondsLeft: secondsLeft(at: now)))
    }

    // MARK: Feeding

    /// A fix matched on-route from the foreground follow loop. Extends the walk
    /// under way, or proposes or confirms one: see ``PendingWalkStart``.
    ///
    /// - Parameter timestamp: when the receiver *took* the fix, not when it was
    ///   delivered. This is what orders this feed against the background one.
    /// - Parameter revision: the line `profile` was built from, read off the
    ///   main actor: see `TrailWalkSession+RouteEdits.swift`.
    /// - Parameter accuracy: the fix's horizontal accuracy, which a turn is
    ///   weighed against: see ``TrailWalkCoverage/direction``.
    /// - Returns: whether this fix *ended* the walk, in which case the caller
    ///   must not publish it: see
    ///   ``recordMatch(hikeID:distance:accuracy:at:)``.
    @discardableResult func recordForegroundMatch(
        hike: Hike,
        profile: RouteProfile,
        distance: Double,
        accuracy: Double,
        revision: String,
        at timestamp: Date
    ) -> Bool {
        let settled = settleOwedLaunchRestore()
        endIfRouteChanged(knowing: (hike.id, revision))
        // Asked of the clock rather than of the fix: a walk must not outlive
        // its bound because the fix that closed it was taken early.
        endIfAbandoned(at: clock())
        if settled, record == nil {
            proposeOrConfirmStart(hike: hike, profile: profile, revision: revision, distance: distance, at: timestamp)
        }
        if record?.hikeID == hike.id { walkedProfile = profile }
        return recordMatch(hikeID: hike.id, distance: distance, accuracy: accuracy, at: timestamp)
    }

    /// A fix matched on-route by the background feed, or by the map's location
    /// with the hike's screen closed. Never proposes a walk, but confirms one a
    /// foreground match proposed. The parameters and the answer are the
    /// foreground feed's.
    @discardableResult func recordBackgroundMatch(
        hikeID: UUID, distance: Double, accuracy: Double, at timestamp: Date, revision: String
    ) -> Bool {
        let settled = settleOwedLaunchRestore()
        endIfRouteChanged(knowing: (hikeID, revision))
        endIfAbandoned(at: clock())
        if settled, record == nil {
            advancePendingStart(hikeID: hikeID, distance: distance, at: timestamp, along: revision)
        }
        return recordMatch(hikeID: hikeID, distance: distance, accuracy: accuracy, at: timestamp)
    }

    /// An accepted fix that did not match `hikeID`'s route: breaks the
    /// coverage, rearms auto-start after an End, and forgets a proposed walk.
    func recordOffRoute(hikeID: UUID) {
        breakCoverage(hikeID: hikeID)
        rearmStart(hikeID: hikeID)
        if pendingStart?.walk.hikeID == hikeID { pendingStart = nil }
    }

    /// How far an accepted fix fell from the route. Both feeds report every fix,
    /// on the route as well: being *back* on the line is what re-arms the
    /// reminder. `nil` is a fix that could not be matched, which is no evidence
    /// either way: see ``OffTrailWatch``. Forwarded only while following. A fix
    /// can arrive minutes late, and one taken before a Resume counts from the
    /// Resume, or the rest would be time off the trail.
    func recordRouteDistance(hikeID: UUID, offRouteMeters: Double?, at date: Date) {
        guard let record, record.hikeID == hikeID, record.phase == .following, let walkedHike else { return }
        reminders?.walkObserved(
            offRouteMeters: offRouteMeters,
            trailTitle: Self.bannerName(of: walkedHike),
            // No later than now: a clock set back leaves the Resume in the
            // future, and every fix would count from the same moment.
            at: min(max(date, record.phaseChangedAt), clock())
        )
    }

    /// Lets a walk along this hike start on its own again after an End: the
    /// hiker left its route, or turned Follow This Trail back on. Changes
    /// nothing of a walk already under way.
    func rearmStart(hikeID: UUID) {
        endedHikeIDs.remove(hikeID)
    }

    /// Ends a walk unmatched for ``TrailWalkPolicy/abandonAfter``. There is no
    /// timer: it is asked on every fix and every return to the foreground.
    func endIfAbandoned(at now: Date? = nil) {
        guard let record, record.isAbandoned(at: now ?? clock()) else { return }
        finish(reason: .abandoned, at: now ?? clock())
    }

    /// - Returns: whether the match closed the walk. The fix that did must not
    ///   be published: with the record cleared it would start a plain follow
    ///   over the finished panel ``BackgroundTrailTracker/walkDidEnd(final:)``
    ///   just queued.
    private func recordMatch(hikeID: UUID, distance: Double, accuracy: Double, at now: Date) -> Bool {
        guard var current = record, current.hikeID == hikeID else { return false }
        // Fixes can arrive out of order: the background feed matches behind an
        // await, and a significant change is often a cached fix. A late one
        // would move the last-seen time backwards, and while paused read ground
        // covered before the stop as the hiker setting off.
        guard now >= current.lastActivityAt else { return false }
        current.lastMatchedAt = now
        guard current.phase == .following else {
            // Seen, so not abandoned, but not walked. Still offered to the
            // sidecar: only these fixes can carry a write the store refused
            // earlier.
            record = current
            reminders?.walkObserved(distanceAlongRoute: distance, at: now)
            persistIfDue(at: now)
            return false
        }
        current.coverage.record(distance: distance, accuracy: accuracy)
        // Kept beside the union, whose maximum is where the walk has been: a
        // pause is anchored where the hiker is.
        current.lastFollowedDistanceMeters = distance
        record = current
        coveredFraction = current.coveredFraction
        metersLeft = Self.metersLeft(of: current)
        estimateFinish(at: now)
        if current.reachesEnd(atMatch: distance) {
            // A refused commit leaves the walk under way.
            if case .refused = finish(reason: .reachedEnd, at: now) { return false }
            return true
        }
        persistIfDue(at: now)
        return false
    }

    // MARK: Start

    /// Whether a matched fix may start a walk on `hike` right now.
    func canStart(_ hike: Hike) -> Bool {
        canStartByHand(hike) && !endedHikeIDs.contains(hike.id) && hike.autoFollowEnabled
    }

    /// Makes `walk` this session's walk and takes it up.
    func adopt(_ walk: TrailWalkRecord, hike: Hike) {
        restore(walk, hike: hike)
        // A walk adopted at launch is often a paused one, and that is the pause
        // a hiker forgets.
        updateReminder(for: walk)
        walkDidStart()
    }

    /// Makes `walk` this session's walk and nothing more, for a stale one the
    /// launch is about to close. Taking that up would arm its reminder, and a
    /// permission prompt with it, and tell the recorder to let go for a walk
    /// that never starts.
    func restore(_ walk: TrailWalkRecord, hike: Hike) {
        // A record from before revisions were kept is taken to be along the
        // line it finds. One that names its line reads nothing of the hike's.
        record = walk.routeRevision == nil ? walk.stamped(along: hike.route) : walk
        adoption = UUID()
        lineLooks.last = nil
        lineLooks.inFlight = nil
        walkedHike = hike
        endedHikeIDs.remove(hike.id)
        hikeWatch.goneHikeIDs.remove(hike.id)
        pendingStart = nil
        lastEndedWalk = nil
        walkedHikeID = hike.id
        phase = walk.phase
        coveredFraction = walk.coveredFraction
        metersLeft = Self.metersLeft(of: walk)
        // Both of a stale walk too: it stays under way if the store refuses its
        // end.
        watchForDeletion(of: hike)
        if walk.warnedOfDarkAt != nil { reminders?.walkWasWarnedOfDark() }
    }

    // MARK: Pause and resume

    /// The hiker tapped Pause.
    ///
    /// - Returns: whether the walk is now paused. The sidecar takes the new
    ///   phase before anything else moves. Nothing later would correct a
    ///   refused write, and a relaunch would bank the whole stop as active
    ///   time.
    @discardableResult func pause() -> Bool {
        let now = clock()
        guard var current = record, current.phase == .following else { return false }
        current.pause(at: now)
        guard persist(current, at: now) else { return false }
        record = current
        phase = .paused
        updateReminder(for: current)
        publishState()
        return true
    }

    /// - Returns: whether the walk is following again. A refusal leaves it
    ///   paused, as in ``pause()``.
    @discardableResult func resume() -> Bool {
        // A reminder's Resume can be about a walk this launch could not read.
        settleOwedLaunchRestore()
        let now = clock()
        guard var current = record, current.phase == .paused else { return false }
        current.resume(at: now)
        current.lastMatchedAt = now
        guard persist(current, at: now) else { return false }
        record = current
        phase = .following
        reminders?.walkDidResumeOrEnd()
        publishState()
        return true
    }

    private func publishState() {
        guard let hikeID = record?.hikeID, let walk = payload(for: hikeID) else { return }
        tracker?.walkStateDidChange(walk, hikeID: hikeID)
    }

    // MARK: End

    @discardableResult func end() -> TrailWalkEnd {
        finish(reason: .ended, at: clock())
    }

    /// Forgets the walk along a hike that was deleted. No row: a walk has to
    /// hang off a hike.
    ///
    /// The open walk is left in the sidecar. A deletion on this device takes
    /// that along, and any other hike can be back: see
    /// ``restoreAtLaunch(now:passingOver:)``.
    func discardWalk(forDeletedHike hikeID: UUID) {
        guard let record, record.hikeID == hikeID else { return }
        guard keepLatestProgress(of: record) else { return }
        // The once-per-walk warnings must re-arm for the next walk.
        reminders?.walkDidStopFollowing()
        clearState()
        hikeWatch.goneHikeIDs.insert(hikeID)
        tracker?.walkDidEnd(final: nil)
    }

    /// Closes the walk under way and writes what it came to.
    ///
    /// Nothing is cleared, published or handed back until the store has
    /// accepted the row and the cleared column together. A refusal puts both
    /// edits back and leaves the walk under way, its warnings still standing.
    @discardableResult func finish(reason: TrailWalkEndReason, at now: Date) -> TrailWalkEnd {
        guard let closing = record else { return .discarded }
        if discardEndingWalkIfHikeGone() { return record == nil ? .discarded : .refused }
        // An abandonment is noticed hours after it happened, so it ends when
        // the walk was last on the route, or the idle hours are banked as
        // active time.
        let endedAt = reason == .abandoned ? closing.lastActivityAt : now
        let kept = closing.coverage.meetsMinimum
        var row: HikeWalk?
        if kept, let hike = walkedHike, hike.isAttached {
            let walk = HikeWalk(closing: closing, at: endedAt, reason: reason)
            context.insert(walk)
            walk.hike = hike
            row = walk
        }
        storedWalk = nil
        guard save(reason: "ending a walk") else {
            // By hand rather than through `ModelContext.rollback()`, which
            // would discard every other pending edit in this shared context,
            // and on iOS 18 leaves the column as written: see
            // ``StoredTileDeletion``.
            if let row {
                row.hike = nil
                context.delete(row)
            }
            storedWalk = closing
            // So that the next milestone writes again rather than wait out the
            // cadence.
            lastPersistedAt = nil
            return .refused
        }
        let lingers = row != nil && reason != .abandoned
        let final = lingers ? Self.payload(for: closing, at: endedAt, state: .finished) : nil
        // Past the commit, because a refused end leaves the warnings standing.
        // Not in `walkDidResumeOrEnd()`: a pause ending is when this watch
        // starts to matter.
        reminders?.walkDidStopFollowing()
        clearState()
        if reason != .abandoned { endedHikeIDs.insert(closing.hikeID) }
        if lingers { lastEndedWalk = row }
        tracker?.walkDidEnd(final: final)
        if let row { walkWasKept(row) }
        return row.map { .kept($0) } ?? .discarded
    }

    private func clearState() {
        reminders?.walkDidResumeOrEnd()
        record = nil
        walkedHike = nil
        adoptedState = nil
        hikeWatch.saves = nil
        walkedProfile = nil
        lastPersistedAt = nil
        lastPersistenceAttemptAt = nil
        persistenceFailures = 0
        walkedHikeID = nil
        startNotice = nil
        offTrailQuestion = nil
        phase = nil
        coveredFraction = 0
        metersLeft = 0
    }

    // MARK: Launch

    /// Adopts a walk left open by the previous launch, or closes it as
    /// abandoned: see
    /// ``OpenHikesModel/openWalkAtLaunch(now:fetchingLocalStates:)``. A read
    /// that throws leaves the sidecar as it was and the restore owed, and
    /// nothing starts a walk until ``settleOwedLaunchRestore()``.
    ///
    /// A walk whose hike is missing is passed over for the next newest, and kept
    /// for as long as its sidecar is: signing out of iCloud takes the hike away
    /// only for a while. ``takeUpWalkLeftOpen(on:along:)`` finds it once the hike
    /// is back.
    ///
    /// Called from the model's init, not from the root view's launch task: a
    /// background relaunch shows no view, and its fixes have to find their
    /// walk.
    ///
    /// - Parameter missing: The hikes whose walks were passed over so far.
    func restoreAtLaunch(now launch: Date? = nil, passingOver missing: [UUID] = []) {
        let now = launch ?? clock()
        owesLaunchRestore = false
        let found = OpenHikesModel.openWalkAtLaunch(now: now) {
            try fetchLocalStates(context).filter { !missing.contains($0.hikeID) }
        }
        switch found {
        case .absent:
            return
        case .unreadable:
            owesLaunchRestore = true
        case let .abandon(state, open), let .resume(state, open):
            if let hike = walkedHikeAtLaunch(open.hikeID) {
                takeUp(open, from: state, along: hike, at: now)
            } else if !owesLaunchRestore {
                guard setAside(open, in: state) else {
                    owesLaunchRestore = true
                    return
                }
                restoreAtLaunch(now: now, passingOver: missing + [open.hikeID])
                takeDownWalk(ofMissingHike: open.hikeID)
            }
        }
    }

    private static func payload(
        for record: TrailWalkRecord,
        at now: Date,
        state: SharedTrailSnapshot.Walk.State? = nil,
        secondsLeft: TimeInterval? = nil
    ) -> SharedTrailSnapshot.Walk {
        SharedTrailSnapshot.Walk(
            state: state ?? (record.phase == .paused ? .paused : .active),
            coveredFraction: record.coveredFraction,
            activeSeconds: record.activeSeconds(at: now),
            secondsLeft: secondsLeft,
            metersLeft: Self.metersLeft(of: record),
            matchedAt: record.lastMatchedAt
        )
    }
}

// MARK: - Readouts

extension TrailWalkSession {
    /// Not observable: the readout that draws it ticks on its own timer.
    func activeSeconds() -> TimeInterval {
        record?.activeSeconds(at: clock()) ?? 0
    }

    func secondsLeft() -> TimeInterval? {
        secondsLeft(at: clock())
    }
}

// MARK: - Names with no window up

extension TrailWalkSession {
    /// Brings in a rename another device sent. On screen the hikes list's
    /// query does it, and behind a walk in a pocket there may be none.
    static func refresh(_ hike: Hike) {
        guard let context = hike.modelContext else { return }
        _ = try? fetchHike(in: context, id: hike.id)
    }

    /// Empty for a hike without a name, which a banner has words of its own
    /// for: see ``MovementReminderWording``.
    static func bannerName(of hike: Hike) -> String {
        refresh(hike)
        return hike.displayTitle
    }
}

// MARK: - Start by hand

extension TrailWalkSession {
    /// Whether the detail's Start may begin a walk on `hike` right now. Looser
    /// than ``canStart(_:)`` on purpose: following off and an End just taken
    /// hold back only the automatic start.
    func canStartByHand(_ hike: Hike) -> Bool {
        record == nil
            && !isRecording
            && hike.isAttached
            && !hike.belongsToActiveRecording(currentHikeID: activeRecordingHikeID())
    }

    /// The hiker tapped Start on the hike's detail. Nothing is covered until a
    /// fix matches the route.
    ///
    /// - Returns: whether a walk started. A refused first write is not a
    ///   refused start: the walk is under way in memory, and the next fix
    ///   writes it.
    @discardableResult func start(hike: Hike, profile: RouteProfile, revision: String) -> Bool {
        let now = clock()
        guard settleOwedLaunchRestore() else { return false }
        endIfAbandoned(at: now)
        endIfRouteChanged(knowing: (hike.id, revision))
        guard canStartByHand(hike), profile.totalDistanceMeters > 0,
              !takeUpWalkLeftOpen(on: hike, along: revision) else { return false }
        let started = TrailWalkRecord(
            hikeID: hike.id,
            routeDistanceMeters: profile.totalDistanceMeters,
            startedAt: now,
            routeRevision: revision
        )
        adopt(started, hike: hike)
        walkedProfile = profile
        persist(started, at: now)
        tracker?.walkDidStart(hikeID: hike.id)
        // A hiker standing at the trailhead produces no fix until they move.
        publishState()
        return true
    }

    func dismissStartNotice() {
        startNotice = nil
    }
}

// MARK: - Auto-start

/// A proposed walk with the hike and the profile, which the background feed
/// has neither of.
private struct ProposedWalk {
    var walk: PendingWalkStart
    let hike: Hike
    let profile: RouteProfile
}

private extension TrailWalkSession {
    /// Proposes a walk along `hike` on a foreground match, or carries the one
    /// already proposed a step further, starting it once it confirms.
    func proposeOrConfirmStart(
        hike: Hike,
        profile: RouteProfile,
        revision: String,
        distance: Double,
        at now: Date
    ) {
        guard canStart(hike), profile.totalDistanceMeters > 0 else {
            if pendingStart?.walk.hikeID == hike.id { pendingStart = nil }
            return
        }
        if var proposed = pendingStart,
           proposed.walk.hikeID == hike.id,
           proposed.walk.record.routeRevision == revision,
           !proposed.walk.isExpired(at: now) {
            proposed.walk.record(distance: distance, at: now)
            pendingStart = proposed
        } else {
            let walk = PendingWalkStart(
                hikeID: hike.id,
                routeDistanceMeters: profile.totalDistanceMeters,
                endsApartMeters: PendingWalkStart.endsApartMeters(of: profile),
                routeRevision: revision,
                distance: distance,
                at: now
            )
            pendingStart = ProposedWalk(walk: walk, hike: hike, profile: profile)
        }
        confirmPendingStartIfDue(at: now, along: revision)
    }

    /// Carries a proposal forward on a background match. Never makes one.
    func advancePendingStart(hikeID: UUID, distance: Double, at date: Date, along revision: String) {
        guard var proposed = pendingStart, proposed.walk.hikeID == hikeID else { return }
        guard !proposed.walk.isExpired(at: date) else {
            pendingStart = nil
            return
        }
        proposed.walk.record(distance: distance, at: date)
        pendingStart = proposed
        confirmPendingStartIfDue(at: date, along: revision)
    }

    /// Starts the proposed walk once the hiker has moved along the route.
    /// ``canStart(_:)`` is asked again, because an End, a saved recording,
    /// following switched off or a deletion can land between a proposal and
    /// this.
    func confirmPendingStartIfDue(at now: Date, along revision: String) {
        guard let proposed = pendingStart, proposed.walk.isConfirmed else { return }
        pendingStart = nil
        let hike = proposed.hike
        guard canStart(hike), proposed.walk.record.isAlong(revision: revision),
              !takeUpWalkLeftOpen(on: hike, along: revision) else { return }
        let started = proposed.walk.confirmedRecord
        adopt(started, hike: hike)
        walkedProfile = proposed.profile
        startNotice = TrailWalkStartNotice(hikeID: hike.id, title: hike.displayTitle)
        // A refused first write leaves the next one due at once.
        persist(started, at: now)
        tracker?.walkDidStart(hikeID: hike.id)
    }
}

// MARK: - A recording just saved

extension TrailWalkSession {
    /// A recording was just saved as `hikeID`, with the hiker standing on the
    /// line it drew. Held as an End is, or the next fix would start a second
    /// walk along the trail they have just finished.
    func recordingDidSave(hikeID: UUID) {
        endedHikeIDs.insert(hikeID)
    }
}

// MARK: - Persistence

private extension TrailWalkSession {
    func persistIfDue(at now: Date) {
        guard let record else { return }
        if persistenceFailures > 0, let lastPersistenceAttemptAt {
            let elapsed = now.timeIntervalSince(lastPersistenceAttemptAt)
            // A start and its first match share a timestamp. Do not spend the
            // prompt retry in that same fix.
            guard elapsed > 0 else { return }
            if persistenceFailures > 1, elapsed < TrailWalkPolicy.persistInterval { return }
        } else if let lastPersistedAt, now.timeIntervalSince(lastPersistedAt) < TrailWalkPolicy.persistInterval {
            return
        }
        persist(record, at: now)
    }

    /// Writes `walk` to the sidecar as the walk in progress. Milestones always
    /// attempt their write, even while automatic retries wait.
    ///
    /// - Returns: whether it may be presented as written down. A refusal puts
    ///   the column back, or a later unrelated save would write a phase nobody
    ///   committed.
    @discardableResult func persist(_ walk: TrailWalkRecord, at now: Date) -> Bool {
        guard let walkedHike, walkedHike.isAttached else {
            // The hike is gone, and the walk goes with it: see
            // ``discardWalkIfHikeGone()``. Not a refusal.
            return true
        }
        let previous = storedWalk
        storedWalk = walk
        lastPersistenceAttemptAt = now
        guard save(reason: "writing the walk in progress") else {
            storedWalk = previous
            persistenceFailures = min(persistenceFailures + 1, 2)
            return false
        }
        lastPersistedAt = now
        persistenceFailures = 0
        return true
    }

    /// Written as the banner goes out rather than at the next milestone, or an
    /// app ended before that would warn again.
    func keepDarkWarning() {
        guard var current = record else { return }
        current.warnedOfDarkAt = clock()
        record = current
        // At the last fix's time and not the clock's, or a fix taken before
        // the banner was out would not make a refused write again.
        persist(current, at: current.lastActivityAt)
    }
}

extension TrailWalkSession {
    /// - Returns: whether the store accepted it. Every caller must read the
    ///   answer: a phase is not a phase until the sidecar holds it.
    @discardableResult func save(reason: String) -> Bool {
        do {
            try commit(context)
            return true
        } catch {
            let description = error.localizedDescription
            Self.logger.error("Could not save while \(reason, privacy: .public): \(description, privacy: .public)")
            return false
        }
    }
}

// MARK: - Coverage

private extension TrailWalkSession {
    /// Closes the walked interval at the last on-route match, so a shortcut off
    /// the trail is not bridged as a lost signal would be.
    ///
    /// The write is offered on every off-route fix, not only the one that made
    /// the break: nothing else during an excursion carries one the cadence
    /// deferred or the store refused, and a relaunch would credit the shortcut.
    func breakCoverage(hikeID: UUID) {
        guard var current = record, current.hikeID == hikeID else { return }
        if current.coverage.lastMatchedDistance != nil {
            current.coverage.breakContinuity()
            record = current
        }
        // The hiker can be off the route for hours, and an unchanged rewrite
        // every cadence is a save and a `@Query` tick for nothing.
        guard storedWalk != current else { return }
        persistIfDue(at: clock())
    }
}

// MARK: - Reminders

private extension TrailWalkSession {
    /// Arms or disarms the reminder that a paused walk is being walked anyway,
    /// for a Pause and for a paused walk adopted at launch.
    ///
    /// Anchored where the hiker last matched, not at the furthest point
    /// covered: after an out-and-back those are half a walk apart. Dated by
    /// ``TrailWalkRecord/phaseChangedAt``, because a pause adopted at launch
    /// can be hours old.
    func updateReminder(for walk: TrailWalkRecord) {
        guard walk.phase == .paused, let walkedHike else {
            reminders?.walkDidResumeOrEnd()
            return
        }
        // A paused hiker is not asked about a trail they have stopped
        // following.
        withdrawOffTrailQuestion()
        reminders?.walkDidPause(
            trailTitle: Self.bannerName(of: walkedHike),
            atDistance: walk.lastFollowedDistanceMeters
                ?? walk.coverage.furthestDistanceMeters,
            on: walk.phaseChangedAt
        )
    }
}
