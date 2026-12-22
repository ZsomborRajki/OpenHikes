//
//  TrailWalkSession.swift
//  OpenHikes
//
//  The walk in progress: the one place a walk is started, fed, paused,
//  ended and written down.
//
//  Following a trail used to answer one question — *where am I on this trail
//  right now* — and forget the answer. This is what remembers it. A walk
//  begins once matched fixes with Follow This Trail on show the hiker moving
//  along the route — see ``PendingWalkStart`` — or on the detail's Start —
//  ``start(hike:profile:)`` — and keeps the union of along-route intervals its consecutive matches spanned, can be
//  paused and resumed, and ends into a `HikeWalk` row the History segment
//  lists. It outlives the screen that started it: popping the detail or
//  opening another trail changes nothing here. A recording asked for on this
//  phone does: it ends the walk first, or is refused — see ``isRecording``.
//
//  One `@Observable` reference type, read by the leaves and never by
//  `HikeDetailView.body`, with its properties split by rate. `walkedHikeID`,
//  `phase` and `walkedHikeTitle` change on a tap; `coveredFraction` and
//  `metersLeft` change per matched fix. The controls and the sheet's row read
//  the first group, the progress row reads the second, and
//  `TrailWalkIsolationTests` is what keeps a fix-rate write from reaching a
//  body that only wanted the phase.
//
//  The record itself is `@ObservationIgnored`: it is the thing that changes
//  most and the thing no body draws. It is written to the sidecar at
//  milestones and at the widget feed's cadence, with one prompt retry after
//  a failure before returning to the cadence for persistent failures.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

/// That a walk started without being asked to, and on which trail.
///
/// The title is taken when the walk starts rather than looked up when the pill
/// draws, so the pill reads nothing of the hike and a rename mid-walk does not
/// redraw it.
struct TrailWalkStartNotice: Equatable {
    let hikeID: UUID
    let title: String
}

@MainActor
@Observable
final class TrailWalkSession {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailWalk")

    // MARK: Coarse — changes on a tap

    /// The hike being walked, or `nil` when nothing is.
    private(set) var walkedHikeID: UUID?
    /// Its name, for the notice another trail's detail shows while this one
    /// holds the walk.
    private(set) var walkedHikeTitle: String = ""
    private(set) var phase: TrailWalkPhase?
    /// The walk that just ended with a record to show, for the screen that
    /// pushes its summary. Cleared by the next start.
    private(set) var lastEndedWalk: HikeWalk?
    /// A walk a matched fix just started, for the pill on the map that says
    /// so — see ``WalkStartedPill``. Cleared by its *x* and by the walk
    /// ending; a walk adopted at launch was already announced and sets none.
    private(set) var startNotice: TrailWalkStartNotice?
    /// What a hiker who has left the walked trail is being asked, or `nil`
    /// while nothing is — see ``OffTrailQuestion``. Asked and withdrawn in
    /// `TrailWalkSession+OffTrail.swift`, which is another file and so cannot
    /// have this `private(set)`; put away here by a pause and by the walk
    /// ending.
    var offTrailQuestion: OffTrailQuestion?

    // MARK: Fine — changes per matched fix

    private(set) var coveredFraction: Double = 0
    /// How far the walk has left, to the end it is going for — see
    /// ``metersLeft(of:)``. It moves on ground already covered too, where
    /// ``coveredFraction`` stands still.
    private(set) var metersLeft: Double = 0

    // MARK: Storage

    @ObservationIgnored private(set) var record: TrailWalkRecord?
    @ObservationIgnored private(set) var walkedHike: Hike?
    /// The walked route's distance and height index, for the time left —
    /// see ``secondsLeft(at:)``. Taken from whichever foreground match or
    /// Start hands one in, so a walk adopted at launch has none until the
    /// detail's follow loop supplies it.
    @ObservationIgnored private(set) var walkedProfile: RouteProfile?
    /// The looks at the walked line — see ``WalkedLineLooks``.
    @ObservationIgnored var lineLooks = WalkedLineLooks()
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored private let tracker: BackgroundTrailTracker?
    @ObservationIgnored let clock: @Sendable () -> Date
    /// The recorder's answer to "which hike is the active draft", which no
    /// walk may be on. A closure rather than the recorder because the recorder
    /// is the single authority on that and this must not become a second one.
    @ObservationIgnored private let activeRecordingHikeID: () -> UUID?
    /// The recorder's answer to whether a recording is under way at all,
    /// which no walk may start beside — the question
    /// ``MovementReminderController/hasActiveRecording`` asks it too, so the
    /// two cannot disagree about one recording.
    ///
    /// Not inferred from the draft: a Start waiting on the permission prompt,
    /// the precision sheet or its journal, and a recovery reading its journal
    /// back, are recordings with no draft yet, and a walk begun in that wait
    /// would be beside one the moment the draft is written.
    ///
    /// Assigned by ``OpenHikesModel/makeWalkSession(_:_:_:_:_:)``. Until it is,
    /// the draft alone answers, which is all a suite about the walk needs.
    @ObservationIgnored var hasActiveRecording: () -> Bool = { false }
    /// Told whenever a walk is taken up — started by hand, confirmed from
    /// matched fixes, or adopted at launch — so the recorder can let go of
    /// the walk a failed *Record Instead* left for a retry, which would
    /// otherwise clock a recording over this one: see
    /// ``HikeRecorder/unclaimedSeed``. Assigned by ``OpenHikesModel``, which
    /// joins the two, as it has the recorder say when a draft is saved.
    @ObservationIgnored var walkDidStart: () -> Void = { /* nothing to tell */ }
    /// Told when a walk ends as a row the store has kept, whatever ended it:
    /// End, the trail's end, a recording taking over, an edit to its line or
    /// abandonment. Assigned by ``OpenHikesModel``, which hands it to
    /// ``AppReviewPrompt``: a walk that reached its trail's end is one of the
    /// moments the rating prompt is asked for after.
    @ObservationIgnored var walkWasKept: (HikeWalk) -> Void = { _ in /* nothing to tell */ }
    /// The reminder a paused walk can produce, when the app has one.
    ///
    /// The same instance the recorder holds, which is what makes "a recording
    /// outranks a followed trail" expressible here as well — see
    /// ``MovementReminderController``. Optional so a suite about the state
    /// machine alone reaches no notification centre.
    @ObservationIgnored let reminders: MovementReminderController?
    @ObservationIgnored private let commit: (ModelContext) throws -> Void
    /// Today's light where the walk on a hike is, given where on its route
    /// the hiker last matched, for the after-dark warning — see
    /// ``DuskWatch``. A closure for the reason ``activeRecordingHikeID`` is
    /// one: the weather manager is the single authority on the reading. Asked
    /// about *this* walk because the badge is not: browsing another trail
    /// moves the badge and leaves the walk where it is.
    @ObservationIgnored let daylight: (UUID, CLLocationCoordinate2D?) -> WeatherDaylight?
    @ObservationIgnored private var lastPersistedAt: Date?
    @ObservationIgnored private var lastPersistenceAttemptAt: Date?
    /// Capped at two: the first failure gets one prompt retry, then attempts
    /// wait for the regular cadence until a write succeeds.
    @ObservationIgnored private var persistenceFailures = 0
    /// The hikes whose walk was ended here, or whose recording was just
    /// saved, each held until the hiker leaves its route or turns following
    /// on again.
    ///
    /// Without it End is not an end: the next accepted on-route fix finds no
    /// record, starts a fresh walk, and the controls come straight back —
    /// most visibly for a walk under 100 m, where End returns nothing and
    /// the detail is still on screen. Cleared by ``recordOffRoute(hikeID:)``
    /// and by turning Follow This Trail back on, which are the two ways a
    /// hiker says they mean to walk this trail again.
    ///
    /// A set, because one hold does not replace another: a walk ended and
    /// then a recording made and saved leave two trails the hiker has just
    /// finished, and starting a walk on a third has finished neither.
    @ObservationIgnored private var endedHikeIDs: Set<UUID> = []
    /// The walk a matched fix has proposed and movement not yet confirmed.
    @ObservationIgnored private var pendingStart: ProposedWalk?
    /// The launch's restore, while a read it needed threw — see
    /// ``settleOwedLaunchRestore()``.
    @ObservationIgnored var owedLaunchRestore: OwedLaunchRestore?

    /// - Parameters:
    ///   - context: where the sidecar column and the finished rows are
    ///     written. The container's main context in the app; a suite passes
    ///     the context its fixtures live in.
    ///   - tracker: the widget and Lock Screen feed, pinned to the walked
    ///     hike for the life of a walk. Optional so a suite about the state
    ///     machine alone needs no App Group.
    ///   - save: the seam the commit goes through, so a test can refuse one
    ///     and watch what the session does with a walk it could not write.
    ///     The same seam ``HikeDeletion/delete(_:store:save:)`` takes. Last,
    ///     so `activeRecordingHikeID` stays the trailing closure it was.
    init(
        context: ModelContext,
        tracker: BackgroundTrailTracker? = nil,
        reminders: MovementReminderController? = nil,
        clock: @escaping @Sendable () -> Date = { Date() },
        activeRecordingHikeID: @escaping () -> UUID? = { nil },
        daylight: @escaping (UUID, CLLocationCoordinate2D?) -> WeatherDaylight? = { _, _ in nil },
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
    }

    // MARK: Questions

    /// Whether `hikeID` is the walk under way.
    func isWalking(_ hikeID: UUID) -> Bool { walkedHikeID == hikeID }

    /// Whether a recording is under way. A hiker walks a trail or records
    /// one, never both: two live sessions meant two Lock Screen stories and
    /// two sets of controls for one hiker. So while one records, nothing
    /// starts a walk, and a recording asked for mid-walk ends the walk first
    /// — see ``RecordingEntry``.
    ///
    /// Either of the recorder's answers holds a walk back: whether a recording
    /// is under way, which is true before its draft exists — see
    /// ``hasActiveRecording`` — and which hike is its draft.
    var isRecording: Bool { hasActiveRecording() || activeRecordingHikeID() != nil }

    /// The trail being walked, by its title, or `nil` when nothing is — what
    /// a recording asked for now would have to end first.
    var walkUnderWayTitle: String? { walkedHikeID == nil ? nil : walkedHikeTitle }

    /// Whether the feeds should publish a fix for `hikeID`: yes for a hike
    /// with no walk, yes for a walk that is following, no for one that is
    /// paused — the widget already says so and a moving dot would contradict it.
    func publishes(hikeID: UUID) -> Bool {
        guard let record, record.hikeID == hikeID else { return true }
        return record.phase == .following
    }

    /// Whether the walk along `hikeID` was ended here and nothing has yet
    /// said the hiker means to walk it again.
    ///
    /// The same boundary ``canStart(_:)`` refuses to start a second walk on,
    /// asked by the feeds rather than by the start path. An End leaves its
    /// closing figures on the Lock Screen for
    /// ``HikeLiveActivityController/finishedDismissAfter``, and the fixes
    /// that keep arriving along the same trail carry no walk — so without
    /// this they read as an ordinary follow and put a second panel beside a
    /// result that was deliberately left up. Cleared by the same two gestures
    /// that rearm the start, which is what makes a genuinely new walk's
    /// activity start normally.
    func hasEndedWalk(hikeID: UUID) -> Bool { endedHikeIDs.contains(hikeID) }

    /// The walk's figures for the widget and the Lock Screen, or `nil` when
    /// `hikeID` is not being walked.
    func payload(for hikeID: UUID, state: SharedTrailSnapshot.Walk.State? = nil) -> SharedTrailSnapshot.Walk? {
        guard let record, record.hikeID == hikeID else { return nil }
        let now = clock()
        return withWayAhead(Self.payload(for: record, at: now, state: state, secondsLeft: secondsLeft(at: now)))
    }

    // MARK: Feeding

    /// A fix matched on-route at `distance` along `hike`, from the foreground
    /// follow loop. Proposes a walk if one may start, or starts the one it
    /// proposed once the hiker has moved along the route — see
    /// ``PendingWalkStart``. Otherwise extends the walk under way, or does
    /// nothing for a hike that is not the walked one.
    ///
    /// - Returns: whether this fix *ended* the walk. A caller that publishes
    ///   the fix afterwards must not: see
    ///   ``recordMatch(hikeID:distance:accuracy:at:)``.
    ///
    /// - Parameter timestamp: when the receiver *took* the fix, which is not
    ///   when the follow loop got round to it. A fix as much as
    ///   ``LocationFixPolicy/foregroundMaximumAge`` old is accepted for
    ///   matching, and stamping one of those with the delivery time is what
    ///   makes half-minute-old evidence look newer than a fix that really is
    ///   — which is the whole of what orders this feed against the background
    ///   one. `nil` for a caller with no fix time to hand, where the clock is
    ///   the honest answer.
    /// - Parameter revision: the line `profile` was built from, as a walk
    ///   names it — ``TrailWalkRecord/routeRevision(of:)`` — which the hike's
    ///   screen works out off the main actor. Asking it of `hike` instead
    ///   reads the line on the main actor, which decodes all of it once any
    ///   save has refreshed the hike, and hashes it on every fix (#1252).
    ///   `nil` asks the hike, for a caller that has no screen's line.
    /// - Parameter accuracy: the fix's horizontal accuracy, which the walk
    ///   weighs a turn against — see ``TrailWalkCoverage/direction``. No
    ///   default, so that every feed has to say. A proposal does without it:
    ///   it starts a walk only once matches have worked outwards from where
    ///   it found the hiker, and that run is a way to be going whatever their
    ///   accuracy. The fix that starts the walk hands the walk its own.
    @discardableResult func recordForegroundMatch(
        hike: Hike,
        profile: RouteProfile,
        distance: Double,
        accuracy: Double,
        revision: String? = nil,
        at timestamp: Date? = nil
    ) -> Bool {
        let now = clock()
        let matchedAt = timestamp ?? now
        let settled = settleOwedLaunchRestore()
        discardWalkIfHikeGone()
        endIfRouteChanged(knowing: revision.map { (hike.id, $0) })
        // Asked of the clock rather than of the fix: whether anything has been
        // seen for six hours is a question about now, and a walk must not
        // outlive its bound because the fix that closed it was taken early.
        endIfAbandoned(at: now)
        if settled, record == nil {
            proposeOrConfirmStart(hike: hike, profile: profile, revision: revision, distance: distance, at: matchedAt)
        }
        if record?.hikeID == hike.id { walkedProfile = profile }
        return recordMatch(hikeID: hike.id, distance: distance, accuracy: accuracy, at: matchedAt)
    }

    /// A fix matched on-route by the background feed, or by the map's
    /// location with the hike's screen closed. Never proposes a walk —
    /// selection alone starts nothing, and neither does a significant
    /// change — but confirms one a foreground match proposed, which is the
    /// hiker who opened the trail at the trailhead and pocketed the phone,
    /// and keeps one accruing while the phone is in a pocket.
    ///
    /// - Returns: whether this fix ended the walk, as above.
    /// - Parameter accuracy: the fix's horizontal accuracy, as above.
    /// - Parameter revision: the line the fix was matched against, as a walk
    ///   names it, which the feed read off the main actor to match it: the
    ///   reason ``recordForegroundMatch(hike:profile:distance:accuracy:revision:at:)``
    ///   takes one, on every fix of a walk in a pocket. `nil` asks the hike.
    @discardableResult func recordBackgroundMatch(
        hikeID: UUID, distance: Double, accuracy: Double, at timestamp: Date, revision: String? = nil
    ) -> Bool {
        let settled = settleOwedLaunchRestore()
        discardWalkIfHikeGone()
        endIfRouteChanged(knowing: revision.map { (hikeID, $0) })
        endIfAbandoned(at: clock())
        if settled, record == nil {
            advancePendingStart(hikeID: hikeID, distance: distance, at: timestamp, along: revision)
        }
        return recordMatch(hikeID: hikeID, distance: distance, accuracy: accuracy, at: timestamp)
    }

    /// An accepted fix that did not match `hikeID`'s route: the hiker is
    /// off the trail. Breaks the walk under way's coverage continuity,
    /// rearms auto-start for a hike whose walk was ended here — leaving the
    /// route is the boundary an End waits for — and forgets a proposed walk,
    /// whose hiker has gone somewhere other than along it.
    func recordOffRoute(hikeID: UUID) {
        breakCoverage(hikeID: hikeID)
        rearmStart(hikeID: hikeID)
        if pendingStart?.walk.hikeID == hikeID { pendingStart = nil }
    }

    /// How far an accepted fix fell from the route, whether or not it matched.
    ///
    /// Fed by every feed — the foreground poll, the map's moves and the
    /// significant changes that carry on in a pocket — and forwarded only
    /// while a walk is actually *following*. A paused walk's hiker is
    /// somewhere else on purpose, and a walk that has ended is not a trail
    /// anybody is on.
    ///
    /// Separate from ``recordOffRoute(hikeID:)`` rather than folded into it,
    /// because that one is about coverage continuity and fires only when a
    /// fix failed to match. This one wants every fix, including the ones that
    /// matched — being *back* on the line is what re-arms the reminder.
    func recordRouteDistance(hikeID: UUID, offRouteMeters: Double?, at date: Date) {
        guard let record, record.hikeID == hikeID, record.phase == .following else { return }
        reminders?.walkObserved(
            offRouteMeters: offRouteMeters,
            trailTitle: walkedHikeTitle,
            at: date
        )
    }

    /// Lets `hikeID` start a walk again after one was ended along it.
    private func rearmStart(hikeID: UUID) {
        endedHikeIDs.remove(hikeID)
    }

    /// Ends a walk that has gone unmatched for ``TrailWalkPolicy/abandonAfter``.
    /// Called on every fix and on every return to the foreground, which is
    /// as often as anything here runs — there is no timer.
    func endIfAbandoned(at now: Date? = nil) {
        guard let record, record.isAbandoned(at: now ?? clock()) else { return }
        finish(reason: .abandoned, at: now ?? clock())
    }

    /// - Returns: whether the match closed the walk. Both callers publish the
    ///   fix they just fed in, and a fix that completed a walk must not be
    ///   published: with the record cleared, `publishes(hikeID:)` says yes and
    ///   `payload(for:)` says nothing, so the write would start a fresh plain
    ///   follow over the finished panel ``walkDidEnd(final:)`` just queued.
    private func recordMatch(hikeID: UUID, distance: Double, accuracy: Double, at now: Date) -> Bool {
        guard var current = record, current.hikeID == hikeID else { return false }
        // A fix something newer has already overtaken says nothing that has
        // not been said better since, and it is not this walk's most recent
        // news whatever order it arrived in. Rejected before the record is
        // touched, because both things it would do are wrong: it would move
        // the walk's last-seen time backwards, and — while paused — offer a
        // stretch of trail the hiker covered *before* they stopped as
        // evidence that they have set off again.
        //
        // Not a hypothetical ordering. ``BackgroundTrailTracker`` matches off
        // the main thread behind an await, so a fix taken earlier can be
        // handed over later than a foreground one; a significant-change
        // delivery is routinely a cached fix from where the hiker set off;
        // and serialising the background feed against itself orders it
        // against nothing else.
        guard now >= current.lastActivityAt else { return false }
        current.lastMatchedAt = now
        guard current.phase == .following else {
            // Seen, so the walk is not abandoned — but not walked. Still
            // offered to the sidecar: a paused walk accrues nothing of its
            // own, so these fixes are the only thing that can carry a write
            // the store refused earlier, and the cadence keeps them cheap.
            record = current
            if current.phase == .paused {
                reminders?.walkObserved(distanceAlongRoute: distance, at: now)
            }
            persistIfDue(at: now)
            return false
        }
        current.coverage.record(distance: distance, accuracy: accuracy)
        // The walk's *position*, kept beside the coverage union rather than
        // derived from it: the union's maximum is where the walk has been,
        // and a pause has to be anchored at where the hiker is. See
        // ``TrailWalkRecord/lastFollowedDistanceMeters``.
        current.lastFollowedDistanceMeters = distance
        record = current
        let fraction = current.coveredFraction
        if coveredFraction != fraction { coveredFraction = fraction }
        let left = Self.metersLeft(of: current)
        if metersLeft != left { metersLeft = left }
        estimateFinish(at: now)
        if current.reachesEnd(atMatch: distance) {
            // A refused commit leaves the walk under way, and the fix that
            // fed it is an ordinary one again.
            if case .refused = finish(reason: .reachedEnd, at: now) { return false }
            return true
        }
        persistIfDue(at: now)
        return false
    }

    // MARK: Start

    /// Whether `hike` may start a walk right now: nothing else is being
    /// walked or recorded, the last walk along it has not just been ended,
    /// following is on, and this is not a recording's own draft.
    func canStart(_ hike: Hike) -> Bool {
        record == nil
            && !isRecording
            && !endedHikeIDs.contains(hike.id)
            && hike.autoFollowEnabled
            && hike.isAttached
            && !hike.belongsToActiveRecording(currentHikeID: activeRecordingHikeID())
    }

    /// Makes `walk` this session's walk and takes it up: what
    /// ``restore(_:hike:)`` sets, then the reminder its phase asks for and
    /// the news that a walk is on.
    private func adopt(_ walk: TrailWalkRecord, hike: Hike) {
        restore(walk, hike: hike)
        // A walk adopted from the sidecar was paused on a previous launch as
        // often as it was started on this one, and the pause a background
        // relaunch inherits is exactly the one a hiker forgets: the phone has
        // been in a pocket since.
        updateReminder(for: walk)
        walkDidStart()
    }

    /// Makes `walk` this session's walk and nothing more, for a walk about to
    /// be closed: the launch's abandoned one is restored only so that
    /// ``finish(reason:at:)`` has a record and a hike to close. Taking it up
    /// would arm a paused walk's reminder, and with it a permission prompt
    /// that runs after the walk is closed, and would tell the recorder to let
    /// go of a walk that never starts.
    private func restore(_ walk: TrailWalkRecord, hike: Hike) {
        // A record from before revisions were kept is taken to be along the
        // line it finds, which is the best evidence there is. Stamped in
        // memory; the next write carries it. One that names its line keeps
        // it, and reads nothing of the hike's.
        record = walk.routeRevision == nil ? walk.stamped(along: hike.route) : walk
        walkedHike = hike
        endedHikeIDs.remove(hike.id)
        pendingStart = nil
        lastEndedWalk = nil
        walkedHikeID = hike.id
        walkedHikeTitle = hike.displayTitle
        phase = walk.phase
        coveredFraction = walk.coveredFraction
        metersLeft = Self.metersLeft(of: walk)
    }

    // MARK: Pause and resume

    /// The hiker tapped Pause.
    ///
    /// - Returns: whether the walk is now paused. A phase is a milestone and
    ///   is committed the way an end is: the record, the screens and both
    ///   feeds are moved only once the sidecar has taken the new phase, so a
    ///   refusal leaves the walk following rather than saying Paused about a
    ///   walk the disk still calls under way. Nothing else would put that
    ///   right — a paused walk accrues nothing to write later, so the
    ///   sidecar's Following would outlive the pause and a relaunch would
    ///   bank the whole stop as active time.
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

    /// The hiker tapped Resume.
    ///
    /// - Returns: whether the walk is following again, refused for the reason
    ///   above — with the walk left paused, which is what it still is on disk.
    @discardableResult func resume() -> Bool {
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

    /// Enabling Follow This Trail rearms auto-start after an End. Neither
    /// direction changes a walk already under way: its phase belongs to
    /// Pause / Resume / End, independently of the detail's live marker.
    func autoFollowDidChange(hikeID: UUID, enabled: Bool) {
        if enabled { rearmStart(hikeID: hikeID) }
    }

    private func publishState() {
        guard let record else { return }
        let now = clock()
        tracker?.walkStateDidChange(
            withWayAhead(Self.payload(for: record, at: now, secondsLeft: secondsLeft(at: now))),
            hikeID: record.hikeID
        )
    }

    // MARK: End

    /// The hiker tapped End. Returns the row it became, a walk under the
    /// minimum that was simply cleared, or a commit the store refused — see
    /// ``TrailWalkEnd``.
    @discardableResult func end() -> TrailWalkEnd {
        finish(reason: .ended, at: clock())
    }

    /// Forgets the walk along a hike that is being deleted. No row: the host
    /// is going, and a walk has to hang off one.
    func discardWalk(forDeletedHike hikeID: UUID) {
        guard let record, record.hikeID == hikeID else { return }
        // As `finish` does: the standing banners are about a walk that no
        // longer exists, and the once-per-walk warnings must re-arm for the
        // next one, or it would never hear that it ends after dark.
        reminders?.walkDidStopFollowing()
        clearState()
        tracker?.walkDidEnd(final: nil)
    }

    /// The same, for a hike that went away without anything telling us.
    ///
    /// `MapSheet`'s swipe is the one deletion that calls the method above; a
    /// deletion mirrored from the hiker's other device calls nothing, and
    /// there is no remote-change handling to hang it off. Checked beside
    /// ``endIfAbandoned(at:)``, on every fix, because until the walk is
    /// cleared no trail can start one — ``canStart(_:)`` needs `record ==
    /// nil` — and every *other* trail offers to end this one on a screen that
    /// no longer exists.
    ///
    /// Nothing is written: the hike is detached, so the sidecar column cannot
    /// be reached through it, and the row goes whole at the next launch —
    /// see ``OpenHikesModel/reclaimOrphanedLocalStates(in:)``.
    private func discardWalkIfHikeGone() {
        guard let record, walkedHike?.isAttached == false else { return }
        discardWalk(forDeletedHike: record.hikeID)
    }

    /// Closes the walk under way and writes what it came to.
    ///
    /// The commit is the whole of it. Nothing here is cleared, published or
    /// handed back until the store has accepted the row and the cleared
    /// column together: on a refusal the inserted row and the cleared
    /// sidecar exist only as pending edits, and a process that exits there
    /// would find a sidecar still describing an open walk with the row gone.
    /// So a refusal puts both edits back by hand — the comment there says why
    /// not through the context's rollback — and leaves the walk under way as
    /// it was, its warnings still standing. ``HikeDeletion`` and ``HikeRecorder``
    /// keep the same order, each by its own means: nothing goes out until the
    /// store has kept it, and a refusal leaves the caller what it had. The
    /// caller here either says so or tries again on the next fix.
    @discardableResult func finish(reason: TrailWalkEndReason, at now: Date) -> TrailWalkEnd {
        guard let closing = record else { return .discarded }
        // An abandonment is noticed long after it happened — six hours later
        // at best, and at the next launch for a walk found stale — so `now` is
        // when nobody was walking any more, not when the walk ended.
        // ``TrailWalkRecord/lastActivityAt`` is the end: the last moment the
        // walk was known to be on the route, and what both abandonment rules
        // are already measured from. Closing at `now` banked the idle hours as
        // active time, which is what the History row and the summary's "Active
        // Time" then said — a four-minute walk swept at the next day's launch
        // read as twenty-four hours. The other two reasons end when they say.
        let endedAt = reason == .abandoned ? closing.lastActivityAt : now
        let kept = closing.coverage.meetsMinimum
        var row: HikeWalk?
        if kept, let hike = walkedHike, hike.isAttached {
            let walk = HikeWalk(closing: closing, at: endedAt, reason: reason)
            context.insert(walk)
            walk.hike = hike
            row = walk
        }
        // The row and the cleared column land in one save.
        walkedHike?.walkInProgress = nil
        guard save(reason: "ending a walk") else {
            // Put both edits back by hand rather than through
            // `ModelContext.rollback()`, which would also discard every other
            // pending edit in this shared main context. Nor would it put the
            // second one back on the iOS 18 floor, where it leaves an
            // attribute written over an existing row as written, with no
            // change pending — see ``StoredTileDeletion`` for what was
            // measured where. Undoing the row by hand as well keeps the pair
            // symmetrical.
            if let row {
                row.hike = nil
                context.delete(row)
            }
            walkedHike?.walkInProgress = closing
            // The column on disk is whatever the last accepted write left, so
            // the next milestone has to write again rather than wait out the
            // cadence.
            lastPersistedAt = nil
            return .refused
        }
        let lingers = row != nil && reason != .abandoned
        let final = lingers ? Self.payload(for: closing, at: endedAt, state: .finished) : nil
        // Nobody is following anything any more, so a standing "Off the trail"
        // is a claim about a walk that is over. Here rather than in
        // `walkDidResumeOrEnd()`, which is about a *pause* ending — a pause
        // ending is when this watch starts mattering, not when it stops. And
        // past the commit, like everything else the end changes: a refused
        // end leaves the walk under way, so its standing warnings still
        // stand, and a once-only warning it has had stays spent — the
        // after-dark one for the walk, the off-trail one for the departure.
        reminders?.walkDidStopFollowing()
        clearState()
        // An ended walk is exactly what has to stop the next matched fix from
        // starting another one.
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
        walkedProfile = nil
        lastPersistedAt = nil
        lastPersistenceAttemptAt = nil
        persistenceFailures = 0
        walkedHikeID = nil
        walkedHikeTitle = ""
        startNotice = nil
        offTrailQuestion = nil
        phase = nil
        coveredFraction = 0
        metersLeft = 0
    }

    // MARK: Launch

    /// Adopts a walk left open by the previous launch, or closes it as
    /// abandoned when it is too old to be the same walk — see
    /// ``OpenHikesModel/openWalkAtLaunch(now:fetchingLocalStates:)`` for the
    /// rule and for why a fetch that fails closes nothing. The walked hike's
    /// own fetch keeps the same promise: one that throws leaves the sidecar
    /// as it was found, and only a fetch that answered with no hike clears
    /// the walk. Either read that throws leaves the restore owed, and nothing
    /// starts a walk until it is settled — see ``settleOwedLaunchRestore()``.
    ///
    /// Called from the model's own init rather than from the root view's
    /// launch task, unlike the other sweeps: a background relaunch never
    /// shows a view, and a fix that arrives in one has to find the walk it
    /// belongs to.
    ///
    /// - Parameter fetchingHike: how the walked hike is read, by its id.
    ///   `nil` reads it from the session's context; a suite hands in one that
    ///   throws, because nothing makes a `ModelContext` throw on demand.
    func restoreAtLaunch(
        now launch: Date? = nil,
        fetchingHike override: ((UUID) throws -> Hike?)? = nil
    ) {
        let now = launch ?? clock()
        let fetch = override ?? fetchWalkedHike
        owedLaunchRestore = nil
        switch OpenHikesModel.openWalkAtLaunch(now: now, fetchingLocalStates: {
            try context.fetch(FetchDescriptor<HikeLocalState>())
        }) {
        case .absent:
            return
        case .unreadable:
            owedLaunchRestore = OwedLaunchRestore(fetchingHike: override)
        case let .abandon(state, stale):
            guard let hike = walkedHikeAtLaunch(stale.hikeID, on: state, fetch: fetch, owing: override) else { return }
            restore(stale, hike: hike)
            finish(reason: .abandoned, at: now)
        case let .resume(state, open):
            guard let hike = walkedHikeAtLaunch(open.hikeID, on: state, fetch: fetch, owing: override) else { return }
            adopt(open, hike: hike)
            tracker?.walkDidStart(hikeID: hike.id)
            // Edited on the other device while this one was not running, so
            // the mirrored route is already the new line. After the start
            // rather than instead of it: the widget and the Lock Screen still
            // show the walk the last launch left them, and it is the end that
            // takes it down.
            checkWalkedLine(at: now)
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
            furthestDistanceMeters: record.coverage.furthestDistanceMeters,
            activeSeconds: record.activeSeconds(at: now),
            startedAt: record.startedAt,
            secondsLeft: secondsLeft,
            metersLeft: Self.metersLeft(of: record)
        )
    }
}

// MARK: - Readouts

extension TrailWalkSession {
    /// The walk's clock, minus its pauses, read now. Not observable — the
    /// readout that draws it ticks on its own timer.
    func activeSeconds() -> TimeInterval {
        record?.activeSeconds(at: clock()) ?? 0
    }

    /// The time left, read now — see ``secondsLeft(at:)``.
    func secondsLeft() -> TimeInterval? {
        secondsLeft(at: clock())
    }
}

// MARK: - Start by hand

extension TrailWalkSession {
    /// Whether the detail's Start may begin a walk on `hike` right now:
    /// nothing else is being walked or recorded, and this is not a
    /// recording's own draft.
    ///
    /// Looser than ``canStart(_:)`` on purpose. Following off and an End just
    /// taken both hold the *automatic* start back, because neither a fix nor a
    /// selection says the hiker means to walk this trail. A tap on Start says
    /// exactly that.
    func canStartByHand(_ hike: Hike) -> Bool {
        record == nil
            && !isRecording
            && hike.isAttached
            && !hike.belongsToActiveRecording(currentHikeID: activeRecordingHikeID())
    }

    /// The hiker tapped Start on the hike's detail.
    ///
    /// Begins the walk now, from wherever the hiker is. Nothing is covered
    /// until a fix matches the route: the follow loop feeds a walk under way
    /// whether or not following is on, so from here on this is the same walk
    /// a matched fix would have started. No ``startNotice`` either — the pill
    /// is news of a start nobody asked for, and this one was asked for.
    ///
    /// - Returns: whether a walk started. A refused first write is not a
    ///   refused start, for the reason ``confirmPendingStartIfDue(at:along:)``
    ///   gives: the walk is under way in memory, and the next fix writes it.
    /// - Parameter revision: the line `profile` was built from, as a walk
    ///   names it, for the reason
    ///   ``recordForegroundMatch(hike:profile:distance:accuracy:revision:at:)``
    ///   takes it. `nil` asks the hike.
    @discardableResult func start(hike: Hike, profile: RouteProfile, revision: String? = nil) -> Bool {
        let now = clock()
        guard settleOwedLaunchRestore() else { return false }
        discardWalkIfHikeGone()
        endIfAbandoned(at: now)
        endIfRouteChanged(knowing: revision.map { (hike.id, $0) })
        guard canStartByHand(hike), profile.totalDistanceMeters > 0 else { return false }
        let started = Self.record(starting: hike, profile: profile, revision: revision, at: now)
        adopt(started, hike: hike)
        walkedProfile = profile
        persist(started, at: now)
        tracker?.walkDidStart(hikeID: hike.id)
        // Now rather than on the first match: a hiker standing at the
        // trailhead produces no fix until they move, and the widget and the
        // Lock Screen should say the walk is on from the tap.
        publishState()
        return true
    }

    /// The pill's *x*. The walk goes on; only the news of it is put away.
    func dismissStartNotice() {
        startNotice = nil
    }
}

// MARK: - Auto-start

/// A proposed walk and what it needs to start: the hike to adopt and the
/// profile to measure it by, which the background feed has neither of.
private struct ProposedWalk {
    var walk: PendingWalkStart
    let hike: Hike
    let profile: RouteProfile
}

private extension TrailWalkSession {
    /// Proposes a walk along `hike` on a foreground match, or carries the one
    /// already proposed a step further — starting it once it confirms.
    ///
    /// A proposal for another hike, another line, or one gone quiet for
    /// ``PendingWalkStart/expiresAfter`` is replaced by one starting here.
    func proposeOrConfirmStart(
        hike: Hike,
        profile: RouteProfile,
        revision known: String?,
        distance: Double,
        at now: Date
    ) {
        guard canStart(hike), profile.totalDistanceMeters > 0 else {
            if pendingStart?.walk.hikeID == hike.id { pendingStart = nil }
            return
        }
        let revision = known ?? TrailWalkRecord.routeRevision(of: hike.route)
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
        confirmPendingStartIfDue(at: now, along: known)
    }

    /// Carries a proposal forward on a background match. Never makes one:
    /// only a match in the trail's own detail, with following on, can.
    func advancePendingStart(hikeID: UUID, distance: Double, at date: Date, along revision: String?) {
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
    ///
    /// ``canStart(_:)`` is asked again here because the background feed
    /// confirms with no hike in hand, and an End, a saved recording, following
    /// switched off or a deletion can all land between a proposal and this.
    ///
    /// - Parameter revision: the line the proposed hike has now, as either
    ///   feed read it off the main actor — see
    ///   ``recordForegroundMatch(hike:profile:distance:accuracy:revision:at:)``.
    ///   `nil` asks the hike.
    func confirmPendingStartIfDue(at now: Date, along revision: String? = nil) {
        guard let proposed = pendingStart, proposed.walk.isConfirmed else { return }
        pendingStart = nil
        let hike = proposed.hike
        let isAlong = revision.map { proposed.walk.record.isAlong(revision: $0) }
            ?? proposed.walk.record.isAlong(hike.route)
        guard canStart(hike), isAlong else { return }
        let started = proposed.walk.confirmedRecord
        adopt(started, hike: hike)
        walkedProfile = proposed.profile
        startNotice = TrailWalkStartNotice(hikeID: hike.id, title: hike.displayTitle)
        // A refused first write is not a refused start: nothing on disk says
        // otherwise yet, and the walk is under way in memory. `persist` left
        // the next write due at once, so the next matched fix writes it.
        persist(started, at: now)
        tracker?.walkDidStart(hikeID: hike.id)
    }
}

// MARK: - A recording just saved

extension TrailWalkSession {
    /// A recording was just saved as `hikeID`, with the hiker standing at
    /// the end of the line it drew.
    ///
    /// Held the way an End is held, because that is what it was: the
    /// recording *was* the walk, and its row is already in the hike's
    /// History. Without this the saved hike opens under the hiker, the follow
    /// loop matches the next fix — on the route by construction — and a
    /// second walk starts along the trail they have just finished, pill and
    /// Lock Screen panel included. Rearmed by the same two gestures as an
    /// End: leaving the route, or turning Follow This Trail back on. Start
    /// stays available, since a tap says the hiker means it.
    func recordingDidSave(hikeID: UUID) {
        endedHikeIDs.insert(hikeID)
    }
}

// MARK: - A walk's line

private extension TrailWalkSession {
    /// A walk beginning now along `hike`, measured along the line it has now
    /// — `revision`, as its screen read it, or the hike's own.
    static func record(
        starting hike: Hike,
        profile: RouteProfile,
        revision: String?,
        at now: Date
    ) -> TrailWalkRecord {
        TrailWalkRecord(
            hikeID: hike.id,
            routeDistanceMeters: profile.totalDistanceMeters,
            startedAt: now,
            routeRevision: revision ?? TrailWalkRecord.routeRevision(of: hike.route)
        )
    }
}

// MARK: - Persistence

private extension TrailWalkSession {
    func persistIfDue(at now: Date) {
        guard let record else { return }
        if persistenceFailures > 0, let lastPersistenceAttemptAt {
            let elapsed = now.timeIntervalSince(lastPersistenceAttemptAt)
            // Start and its first match share a timestamp. Do not spend the
            // prompt retry twice in that same fix, or across the two feeds.
            guard elapsed > 0 else { return }
            if persistenceFailures > 1, elapsed < TrailWalkPolicy.persistInterval { return }
        } else if let lastPersistedAt, now.timeIntervalSince(lastPersistedAt) < TrailWalkPolicy.persistInterval {
            return
        }
        persist(record, at: now)
    }

    /// Writes `walk` to the sidecar as the walk in progress.
    ///
    /// - Returns: whether it may be presented as written down. A refusal puts
    ///   the column back by hand — the same undo ``finish(reason:at:)`` does,
    ///   and for the same reason: the write exists only as a pending edit, so
    ///   a context left holding it would hand a later unrelated save a phase
    ///   nobody committed. The successful-write marker moves only on commit;
    ///   a separate attempt marker bounds automatic retries. Explicit
    ///   milestones always attempt their write, even during that retry wait.
    @discardableResult func persist(_ walk: TrailWalkRecord, at now: Date) -> Bool {
        guard let walkedHike, walkedHike.isAttached else {
            // No sidecar to reach: the hike is gone, the walk goes with it at
            // the next fix — ``discardWalkIfHikeGone()`` — and the row left
            // behind names a hike no launch can fetch, so nothing can be
            // restored from it. Not a refusal; there is nothing to refuse.
            return true
        }
        let previous = walkedHike.walkInProgress
        walkedHike.walkInProgress = walk
        lastPersistenceAttemptAt = now
        guard save(reason: "writing the walk in progress") else {
            walkedHike.walkInProgress = previous
            persistenceFailures = min(persistenceFailures + 1, 2)
            return false
        }
        lastPersistedAt = now
        persistenceFailures = 0
        return true
    }
}

extension TrailWalkSession {
    /// - Returns: whether the store accepted it. Every caller reads the
    ///   answer: a walk's phase is not a phase until the sidecar holds it,
    ///   and a walk that ends is the one commit with nothing behind it to try
    ///   again.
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
    /// Closes the walked interval at the last on-route match, so the fix that
    /// brings the hiker back to the trail starts a fresh one.
    ///
    /// The gap bound bridges a *lost signal*, on the reasoning that the
    /// hiker probably did walk the stretch in between. Here the evidence is
    /// the opposite: a fix was accepted, matched, and found off the route.
    /// Without this, cutting a switchback by road and rejoining within
    /// ``TrailWalkPolicy/gapBoundMeters`` hands the union the whole shortcut —
    /// and this is the coverage that reaches `HikeWalk`, History, Show on Map
    /// and the completion rule. The same statement a pause makes, made by the
    /// matcher instead of the hiker.
    ///
    /// Kept to the cadence rather than committed like a milestone: this
    /// arrives per fix, and a walk that never comes back to the route is
    /// abandoned or ended, both of which write.
    ///
    /// Which is why the write is offered on *every* off-route fix and not
    /// only on the one that made the break. An excursion accrues nothing of
    /// its own, so these fixes are the only thing that can carry a write the
    /// cadence deferred or the store refused — the same reason a paused
    /// walk's matches still reach ``persistIfDue(at:)``. Without that, a
    /// break made inside the 45-second window would live in memory alone,
    /// and a relaunch during the excursion would restore the old anchor and
    /// credit the shortcut after all.
    func breakCoverage(hikeID: UUID) {
        guard var current = record, current.hikeID == hikeID else { return }
        if current.coverage.lastMatchedDistance != nil {
            current.coverage.breakContinuity()
            record = current
        }
        // Nothing to carry once the sidecar holds this record: the hiker can
        // be off the route for hours, and an unchanged rewrite every cadence
        // is a save and a `@Query` tick for nothing. A refused write left the
        // column as it was, so it still differs here and is still retried.
        guard walkedHike?.walkInProgress != current else { return }
        persistIfDue(at: clock())
    }
}

// MARK: - Reminders

private extension TrailWalkSession {
    /// Arms or disarms the reminder that a paused walk is being walked anyway.
    ///
    /// One function for the two places a walk's phase is set from a record —
    /// the hiker's own Pause, and a walk adopted from the sidecar at launch —
    /// because a relaunched pause is exactly the one a hiker forgets and the
    /// two must not disagree about what watches it.
    ///
    /// Anchored at the position the walk had reached rather than at a
    /// coordinate: the feeds a paused walk still hears from speak in distance
    /// along this route, and that is the measurement — which is also why the
    /// controller takes the displacement in either direction, so a hiker who
    /// covers the trail backwards while paused is noticed just the same.
    ///
    /// Stamped with the record's own ``TrailWalkRecord/phaseChangedAt``
    /// rather than with the clock, for the same reason one function serves
    /// both callers: a pause adopted at launch happened whenever the hiker
    /// tapped it, possibly hours before this process existed, and dating it
    /// from launch would hand the watch a boundary every fix taken during the
    /// pause falls before.
    ///
    /// The *position*, emphatically not the coverage maximum. A hiker who
    /// went out to a summit and came back down before pausing has a maximum
    /// half a walk away from where they are standing, and anchoring there
    /// told them they had covered eight hundred metres for standing still.
    func updateReminder(for walk: TrailWalkRecord) {
        guard walk.phase == .paused else {
            reminders?.walkDidResumeOrEnd()
            return
        }
        // A paused walk's hiker is somewhere else on purpose, and is not
        // asked about a trail they have stopped following.
        withdrawOffTrailQuestion()
        reminders?.walkDidPause(
            trailTitle: walkedHikeTitle,
            atDistance: walk.lastFollowedDistanceMeters
                ?? walk.coverage.furthestDistanceMeters,
            on: walk.phaseChangedAt
        )
    }
}
