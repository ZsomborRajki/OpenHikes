//
//  BackgroundTrailTracker.swift
//  OpenHikes
//
//  Keeps the widget trail snapshot fresh from three places:
//  a throttled foreground push (`publishLiveFix`, called from
//  HikeDetailView's existing auto-follow loop — no extra permission needed);
//  the map's own location, each time the hiker has moved appreciably with
//  the app in front and that screen closed (`hikerMoved(to:)`); and
//  significant-location-change delivery, which can relaunch this app after
//  it's been suspended or terminated.
//
//  Deliberately a *separate* CLLocationManager from LocationManager — that
//  one's continuous, when-in-use, foreground-tuned behavior (see its own
//  header comment) is left untouched. This manager only ever asks for Always
//  authorization, and only once the user turns on Background Trail Tracking
//  in Settings.
//
//  Separate manager, shared *registration*, and the difference is the whole of
//  ``SignificantLocationRegistration``: significant-change monitoring
//  registers the app rather than the manager it was asked of, so the `start`
//  and `stop` calls below do not reach CoreLocation directly. They state this
//  feature's wish, and the registration decides — which is what stops
//  `syncMonitoring` ending a paused recording's watch along with this one.
//
//  Significant-change monitoring (unlike continuous background updates)
//  relies on neither `allowsBackgroundLocationUpdates` nor the "Location
//  updates" background mode — the app declares both, but only the hike
//  recorder uses them (see `HikeRecorder+State`). That's what keeps this feed
//  battery-friendly and free of the persistent background-location indicator.
//
//  It does not make the feed free, though: iOS's periodic "has been using
//  your location in the background" reminder is keyed on background location
//  *use*, not on the indicator, and every significant change wakes or
//  relaunches this app. Nor does it make the argument above a promise about
//  what the hiker sees: this app declares both the mode and the flag for the
//  recorder's sake, and a device left armed has been reported showing the
//  system's background-location indicator with no process behind it. So
//  monitoring is armed only while it has something to do — see
//  ``syncMonitoring(trackingEnabled:)``, and ``TrailRegion`` for the
//  condition that finally makes "something to do" untrue again.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import SwiftData
import Synchronization

/// The slice of `CLLocationManager` this tracker uses: authorization, and
/// significant-location-change delivery.
///
/// Exists so the background-relaunch path has a seam. It is the app's least
/// testable surface and its most failure-prone one — a relaunch has no
/// in-memory state, so everything it does is decided by authorization, by
/// what `UserDefaults` says the selection was, and by a fix arriving through a
/// delegate callback. None of those three could be driven from a test while
/// this was a `private let manager = CLLocationManager()`.
///
/// The members are renamed rather than reusing `CLLocationManager`'s own, and
/// authorization is exposed as two questions rather than as a
/// `CLAuthorizationStatus`: neither `.authorizedAlways` nor the
/// significant-change API exists on every Apple platform the sources still
/// guard for. The `#if os(iOS)` guards therefore live in the adapter below,
/// and the tracker itself has one code path — which is also the one the tests
/// drive.
protocol SignificantLocationMonitor: AnyObject {
    /// Whether Always authorization is granted right now.
    var isAlwaysAuthorized: Bool { get }
    /// Whether asking for it could still change that — i.e. the user has
    /// neither granted nor refused it yet.
    var canRequestAlwaysAccess: Bool { get }

    var monitorDelegate: CLLocationManagerDelegate? { get set }

    func requestAlwaysAccess()
    func startSignificantLocationUpdates()
    func stopSignificantLocationUpdates()
}

@Observable
final class BackgroundTrailTracker: NSObject {
    private let monitor: any SignificantLocationMonitor
    /// Registers the tracked trail's region with the system and reports what
    /// it says about it — the proximity half of the arming decision.
    private let regionMonitor: any TrailRegionMonitor
    /// What the system last said about that region.
    ///
    /// In memory and nowhere else, which is the whole privacy argument for
    /// taking the decision this way: the answer survives a launch as a
    /// question the system can be re-asked, not as a coordinate this app
    /// wrote down. Starts ``TrailRegionState/unknown``, which arms.
    private var regionState: TrailRegionState = .unknown
    /// The trail-region work, as one chain rather than a slot.
    ///
    /// Held so a test can wait for it — see ``waitForTrailRegionWatch()`` —
    /// and so the next piece of work can wait for it, which is the part that
    /// matters in the app: a launch asks for this twice, from `init` and
    /// again from CoreLocation's first authorization callback, and the two
    /// used to overwrite each other here and run side by side. Each piece now
    /// awaits the one before it and re-checks its own precondition, so the
    /// second is a no-op instead of a second round trip. See
    /// ``queueRegionWork(_:)``.
    private var regionWatchTask: Task<Void, Never>?
    /// Whether the system is already being watched.
    ///
    /// Never reset. The real monitor keeps one event loop for the life of the
    /// process and `clearTrailRegion()` does not take it down — what it takes
    /// down is the condition — so once this is true, asking again buys
    /// nothing. Re-enabling the feature skips straight to the selection that
    /// registers, and until one does, the system has no condition to report
    /// on and ``regionState`` stays ``TrailRegionState/unknown``, which arms.
    private var isWatchingTrailRegion = false
    private let defaults: UserDefaults
    /// The Lock Screen, when the app has one. A trail being followed is the
    /// second thing this app can put there — see
    /// ``publishFollowActivity(_:)``. Optional so a suite gets a tracker that
    /// cannot reach ActivityKit.
    let liveActivityController: HikeLiveActivityController?
    /// Reads the current time for the two throttles below — injectable so a
    /// test can step across a 45-second window rather than wait it out.
    let clock: @Sendable () -> Date
    private let container: ModelContainer
    /// Where the selected hike's line is read for its snapshot: off the main
    /// actor, once for this and the map's other readers — see ``SelectedLine``.
    /// Internal, with the one below, for `BackgroundTrailTracker+SelectedLine.swift`.
    let lines: SelectedLine
    /// The line the selection's snapshot was published from, watched so a
    /// line written under the same hike is published too.
    var followedLine: FollowedLine?
    /// The hike background delivery should match fixes against. Seeded at
    /// launch from `SettingsKey.lastSelectedHikeID` (written by `OpenHikesModel`)
    /// since a background relaunch has no in-memory selection to read.
    ///
    /// Pinned to the walked hike while a walk is under way — see
    /// ``walkDidStart(hikeID:)``.
    private(set) var trackedHikeID: UUID?
    /// The hike being walked, which outranks the selection for as long as
    /// the walk lives: a hiker who locks the phone, or who opens another
    /// trail to compare it, keeps accruing coverage on significant-change
    /// updates against the trail they are actually on.
    private(set) var walkedHikeID: UUID?
    /// A selection change that arrived while a walk held the tracked hike,
    /// applied when the walk ends. A box rather than a bare optional because
    /// "deselected" and "never changed" are different answers.
    private var deferredSelection: DeferredSelection?
    /// Where a background match's coverage goes. Weak because the session
    /// holds this tracker, and both live for the app's life either way.
    weak var walkSession: TrailWalkSession?
    /// Invalidates detached selection work when a newer selection arrives.
    private var selectionRevision: UInt64 = 0
    private var selectionPublishTask: Task<Void, Never>?
    private let selectionGeneration: SelectionGeneration
    /// Shared with the launch sweep so static pinned-trail commits use this
    /// feed's ordering boundary, rather than an independent writer.
    let snapshotWriter: SnapshotWriter

    /// The background fix currently being matched against the route, and the
    /// counter that bounds a wait on it.
    ///
    /// One handle rather than one per fix, because each publication awaits the
    /// one it replaced: matching reads ``lastMatchedDistance`` and writes it
    /// back, so two fixes matched concurrently would each continue from where
    /// the hiker was *before* the other one — which on a loop or an
    /// out-and-back is the exact ambiguity that reference exists to resolve.
    private var backgroundMatchTask: Task<Void, Never>?
    private var backgroundMatchSequence: UInt64 = 0

    /// The last fix matched, and the screens matching fixes themselves: see
    /// `BackgroundTrailTracker+Moves.swift`, which is why neither is private.
    @ObservationIgnored var lastMatchedFix: MatchedFix?
    @ObservationIgnored var screenFeeds: [UUID: ScreenFeed] = [:]

    /// The App Group write currently in flight for the live fix, and the
    /// counter that bounds a wait on it. Chained for ordering — see
    /// ``updateStoredLiveFix(_:input:elevation:walk:)``.
    private var fixPublishTask: Task<Void, Never>?
    private var fixPublishSequence: UInt64 = 0

    /// Last distance-along-route a fix was actually matched at — the
    /// continuity reference `RouteProfile.nearestPointHeadingFirst` matches
    /// the next background fix against, so GPS noise on loops/switchbacks
    /// can't jump the match while a fix's course has nothing to say against
    /// it. Persisted so it survives a background relaunch, which starts with
    /// no in-memory state at all.
    private var lastMatchedDistance: Double? {
        get {
            defaults.object(forKey: SettingsKey.lastMatchedDistance) != nil
                ? defaults.double(forKey: SettingsKey.lastMatchedDistance)
                : nil
        }
        set {
            if let newValue {
                defaults.set(newValue, forKey: SettingsKey.lastMatchedDistance)
            } else {
                defaults.removeObject(forKey: SettingsKey.lastMatchedDistance)
            }
        }
    }

    /// Throttles `publishLiveFix`: only actually writes roughly every
    /// `foregroundPublishInterval`, or immediately when on/off-route status
    /// flips — avoids spending the widget's reload budget on a per-second feed.
    private var lastForegroundPublish: (date: Date, wasOnRoute: Bool)?
    private static let foregroundPublishInterval: TimeInterval = 45

    /// When the status-flip bypass was last taken.
    ///
    /// The bypass exists so that genuinely losing the trail reaches the widget
    /// at once rather than up to 45 s later, and that's worth keeping — but
    /// unbounded it is a hole straight through the throttle it bypasses. A
    /// hiker flipping on and off with ordinary GPS noise took it on every fix,
    /// each time costing a `SharedStore.load`, a re-encode, an atomic App Group
    /// write and a `WidgetCenter.reloadTimelines`. WidgetKit throttles a widget
    /// that overruns its daily reload budget, so the unbounded bypass degrades
    /// the very feature it's trying to keep fresh.
    private var lastStatusFlipPublish: Date?
    /// Floor under that bypass: the first flip is immediate, a second one waits.
    private static let statusFlipInterval: TimeInterval = 30

    /// How far off the trail counts as having left it, once already on it.
    ///
    /// Hysteresis, so a fix hovering either side of the follow threshold isn't
    /// a status change at all. Coming *back* still uses the plain threshold, so
    /// regaining the trail is as prompt as it ever was; only leaving it is
    /// grudging, and only by the width of this band.
    private static let offRouteExitHysteresisMultiplier: Double = 1.5
    private static let offRouteExitMeters = RouteProfile.followMatchThresholdMeters * offRouteExitHysteresisMultiplier

    /// - Parameters:
    ///   - monitor: significant-change delivery. Deliberately a *separate*
    ///     manager from `LocationManager`'s — see the file comment.
    ///   - regionMonitor: the system's answer to "is the phone near the
    ///     tracked trail". A suite passes a fake, because every interesting
    ///     path belongs to a process it did not start — see
    ///     ``TrailRegionMonitor``.
    ///   - defaults: where the selection, the settings toggle and the matching
    ///     continuity reference are read from. A test passes a suite of its
    ///     own rather than editing the ones the host app is using.
    ///   - clock: reads the current time for the publish throttles.
    ///   - widgetReload: the redraw seam. A suite hands this a counter so
    ///     that a call site going back to `WidgetCenter` directly — and so
    ///     bypassing the recording gate — fails a test instead of quietly
    ///     spending the reload budget. See ``TrailWidgetReload``.
    ///   - lines: where a selected hike's line is read. The app hands every
    ///     reader of the selection the same one.
    init(
        container: ModelContainer,
        monitor: (any SignificantLocationMonitor)? = nil,
        regionMonitor: (any TrailRegionMonitor)? = nil,
        defaults: UserDefaults = .standard,
        liveActivityController: HikeLiveActivityController? = nil,
        clock: @escaping @Sendable () -> Date = { Date() },
        widgetReload: TrailWidgetReload = .system,
        lines: SelectedLine = SelectedLine()
    ) {
        let initialGeneration = SelectionGeneration()
        self.container = container
        self.lines = lines
        self.monitor = monitor ?? CLLocationManager()
        self.regionMonitor = regionMonitor ?? SystemTrailRegionMonitor.shared
        self.defaults = defaults
        self.liveActivityController = liveActivityController
        self.clock = clock
        selectionGeneration = initialGeneration
        snapshotWriter = SnapshotWriter(generation: initialGeneration, widgetReload: widgetReload)
        super.init()
        self.monitor.monitorDelegate = self
        trackedHikeID = UUID(uuidString: defaults.string(forKey: SettingsKey.lastSelectedHikeID) ?? "")
        // Re-taken on every launch, and the *down* half is the load-bearing
        // one. Significant-change monitoring outlives the process that armed
        // it — that is what makes it able to relaunch an app, and it is why a
        // force-quit does not clear it — so this is the one place a
        // registration left over from a previous launch can be cancelled.
        // `HikeRecorder+State` says the same thing about the same mechanism.
        // Arming here costs nothing the system was not going to deliver
        // anyway: the wake that started this launch is already paid for.
        syncMonitoring()
        syncTrailRegion()
    }

    // MARK: Selection

    /// Called whenever the app's selected hike changes. Snapshots the SwiftData
    /// values on-main, then prepares and writes the widget payload off-main so
    /// a long GPX cannot consume most of the tap's frame — the line included,
    /// which is read off the main actor too, by ``SelectedLine``.
    func hikeSelectionChanged(to hike: Hike?) {
        // A walk holds the tracked hike, the widget and the Lock Screen until
        // it ends — opening another trail to compare it is not leaving the
        // walk. The selection is remembered and applied at the end.
        if walkedHikeID != nil {
            deferredSelection = DeferredSelection(hike: hike)
            // The line followed is the one being left, and the selection
            // applied at the end follows its own: a write to the old one, or
            // a comparison of it still in flight, must not be announced over
            // this one.
            followedLine = nil
            return
        }
        // Before the id changes, so the activity that comes down is the one
        // for the trail being left rather than a lookup against the new one.
        if hike?.id != trackedHikeID { endFollowActivity(hikeID: nil) }
        trackedHikeID = hike?.id
        // Whatever the system last said was about the trail being left.
        // Dropped here rather than overwritten below, because the new region
        // is computed off the main actor and the gate must not answer the
        // proximity question about the previous trail in between. Unknown
        // arms, so the window costs at most a few armed milliseconds and
        // never a missed fix.
        regionState = .unknown
        // The selection is half of what decides whether monitoring should be
        // running at all, so deselecting is what stands it down: nothing else
        // will, and the settings toggle deliberately stays on across it.
        syncMonitoring()
        lastMatchedDistance = nil
        lastForegroundPublish = nil
        lastStatusFlipPublish = nil
        selectionRevision &+= 1
        let revision = selectionRevision
        selectionGeneration.update(to: revision)
        selectionPublishTask?.cancel()

        // The line, read once off the main actor for this and the map's other
        // readers, with the length stored beside it, and the rest read here,
        // where the hike lives. The points are counted once the line lands:
        // counting reads `route`, which on the main actor decodes all of it
        // (#1232). No selection, and a line of one point or none, are both
        // nothing to draw — see ``selectionInput(_:reading:)``.
        followedLine = hike.map(followLine(of:))
        let line = followedLine?.read
        let columns = hike.map(HikeRouteInput.init(columnsOf:))
        selectionPublishTask = Task { [weak self] in
            defer { self?.finishSelectionPublish(revision: revision) }
            guard let input = await Self.selectionInput(columns, reading: line) else {
                await self?.clearSelection(columns?.hikeID, revision: revision)
                return
            }
            await self?.publishSelection(input, revision: revision)
        }
    }

    /// Releases the in-flight handle once a publication ends, whichever way it
    /// ended.
    ///
    /// It has to be every exit, not just the successful one: `publishLiveFix`
    /// reads this property as "a snapshot is still being written, don't race
    /// it", so a publication that returned through one of its guards without
    /// clearing it would silently stop the live feed until the next selection.
    /// Revision-guarded because a *newer* selection has already stored its own
    /// task here, and clearing that would hand the same window to the feed.
    private func finishSelectionPublish(revision: UInt64) {
        guard selectionRevision == revision else { return }
        selectionPublishTask = nil
    }

    /// Whether a selection publication is still in flight.
    ///
    /// A test seam. The property it reports gates `publishLiveFix`, and the
    /// failure it exists to catch — a publication ending without releasing it —
    /// is invisible from the outside: the store looks right and the feed is
    /// simply dead.
    var isPublishingSelection: Bool { selectionPublishTask != nil }

    /// Waits for the latest selection publication. The detail view uses this
    /// before starting its live-fix loop so the first fix cannot race and be
    /// overwritten by the trail's initial snapshot.
    ///
    /// Loops rather than awaiting once, because "the latest" can change while
    /// this is suspended: a selection arriving mid-wait cancels the task being
    /// awaited, and a cancelled task returns through its guards almost at once.
    /// Awaiting once would therefore resolve *earlier* than a quiet wait would,
    /// and hand the caller a store still holding the previous trail.
    ///
    /// The revision also bounds the loop, so a handle left behind by some
    /// future path that forgets to release it is a stale flag rather than a
    /// spin: an already-finished task at an unchanged revision ends the wait.
    func waitForSelectionPublish() async {
        var awaitedRevision: UInt64?
        while let task = selectionPublishTask, awaitedRevision != selectionRevision {
            awaitedRevision = selectionRevision
            await task.value
        }
    }

    // MARK: Foreground feed

    /// Called from `HikeDetailView`'s auto-follow loop, which advances once per
    /// published fix. Throttled internally — does not write on every call.
    ///
    /// - Parameter match: the fix's nearest point on the route, however far
    ///   off it fell — this decides with its own thresholds whether that is
    ///   on the trail — or `nil` for a fix that could not be matched at all.
    ///   Its coordinate is the one published, never one read back from its
    ///   distance: across a pause a distance can name the far end of the
    ///   drive (#1350).
    /// - Parameter walk: what the walk along this hike has recorded so far,
    ///   or `nil` when nothing is being walked. Written into the snapshot
    ///   beside the fix, so the widget and the Lock Screen read coverage and
    ///   position from the same bytes.
    /// - Parameter line: the line `profile` was built from, and the length
    ///   stored beside it, as the hike's screen read them off the main actor —
    ///   see ``liveFixInput(of:line:)``.
    func publishLiveFix(
        hike: Hike,
        profile: RouteProfile,
        match: (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)?,
        line: SelectedLine.Line? = nil,
        walk: SharedTrailSnapshot.Walk? = nil
    ) {
        // The first poll waits for selection publication in HikeDetailView.
        // Keep this guard as a backstop for any other caller; the next poll
        // retries rather than racing the initial snapshot.
        guard hike.id == trackedHikeID, selectionPublishTask == nil else { return }

        let now = clock()
        // Ahead of the throttle, which is the widget's reload budget and not
        // the reminder's: the off-trail dwell is timed from the first fix past
        // its threshold, and rejoining is what re-arms it, so a report held
        // back 45 s would make the one late and could miss the other.
        reportRouteDistance(hikeID: hike.id, offRouteMeters: match?.offRouteMeters, at: now)

        // Leaving the trail takes the wider threshold, rejoining it the normal
        // one, so noise around the follow distance doesn't read as a status
        // change in the first place.
        let wasOnRoute = lastForegroundPublish?.wasOnRoute ?? false
        let threshold = wasOnRoute ? Self.offRouteExitMeters : RouteProfile.followMatchThresholdMeters
        let isOnRoute = (match?.offRouteMeters).map { $0 <= threshold } ?? false

        if let last = lastForegroundPublish {
            let intervalElapsed = now.timeIntervalSince(last.date) >= Self.foregroundPublishInterval
            // A flip may bypass the interval, but not more often than
            // `statusFlipInterval` — the first one is free, the flapping isn't.
            let flipped = isOnRoute != last.wasOnRoute
            let flipAllowed = flipped
                && (lastStatusFlipPublish.map { now.timeIntervalSince($0) >= Self.statusFlipInterval } ?? true)
            guard intervalElapsed || flipAllowed else { return }
            if flipAllowed { lastStatusFlipPublish = now }
        }
        lastForegroundPublish = (now, isOnRoute)

        // Values, taken here because a `Hike` belongs to its context and
        // cannot leave the main actor. Everything the write path does with
        // them happens off it.
        let input = Self.liveFixInput(of: hike, line: line)
        guard isOnRoute, let match else {
            updateStoredLiveFix(nil, input: input, elevation: SnapshotElevation(profile), walk: walk)
            return
        }
        lastMatchedDistance = match.distanceAlongRoute
        updateStoredLiveFix(
            SharedTrailSnapshot.LiveFix(
                coordinate: .init(latitude: match.coordinate.latitude, longitude: match.coordinate.longitude),
                distanceAlongRouteMeters: match.distanceAlongRoute,
                offRouteMeters: match.offRouteMeters,
                timestamp: .now,
                elevationMeters: profile.sample(atDistance: match.distanceAlongRoute)?.elevation
            ),
            input: input,
            elevation: SnapshotElevation(profile),
            walk: walk
        )
    }

    // MARK: Background feed

    /// Matches a fix against the persisted selection and publishes it: a
    /// significant change, or a move the map's location noticed.
    ///
    /// Internal for `BackgroundTrailTracker+Moves.swift`.
    ///
    /// The main actor's share is the fix policy check and nothing else. What
    /// follows it — reading the hike, building a `RouteProfile` and projecting
    /// the fix onto it — is a route-sized SwiftData materialisation and then
    /// O(route points) twice over, and this is the feed that pays it in full:
    /// a relaunched process has no profile in memory, so a hike imported from
    /// a five-hour GPX rebuilds all twenty thousand points before it can say
    /// where the hiker is.
    func handleBackgroundFix(_ location: CLLocation, from source: FixSource = .significantChange) {
        guard isMatchable(location) else { return }
        // Before the match rather than inside it, and before the tracked hike
        // is even read. Matching is the only thing that used to reach the
        // session here, so a hiker who left the trail produced nothing but
        // unmatched significant changes and the six-hour rule never fired
        // while the app stayed backgrounded — the widget and the Lock Screen
        // kept an off-trail walk indefinitely. The foreground path checks on
        // every fix; this is the same check on every accepted one.
        walkSession?.endIfAbandoned()
        // Kept even though monitoring is now disarmed on deselection: a fix
        // already in flight can still land in the window between the two.
        guard let hikeID = trackedHikeID else { return }
        guard takes(location, from: source, for: hikeID) else { return }

        let modelContainer = container
        let coordinate = location.coordinate
        let accuracy = location.horizontalAccuracy
        let heading = LocationFixPolicy.course(of: location)
        let timestamp = location.timestamp
        let revision = selectionRevision
        let previous = backgroundMatchTask
        backgroundMatchSequence &+= 1
        let sequence = backgroundMatchSequence
        backgroundMatchTask = Task { [weak self] in
            defer { self?.finishBackgroundMatch(sequence: sequence) }
            // Strictly after the fix before it, so the continuity reference
            // read below is the one that fix actually matched at.
            await previous?.value
            guard let self, selectionRevision == revision, trackedHikeID == hikeID else { return }
            // Continuity from the last match, which the course outranks on
            // every fix here rather than after `FollowAnchor`'s three: these
            // fixes are hundreds of metres apart, and three of them on the
            // wrong leg of an out-and-back is most of the walk home (#836).
            // The same rule covers what the foreground's re-seeding does for
            // an unconfirmed anchor, so a reference `publishLiveFix` left
            // behind is never more than one coursed fix from being corrected.
            // A fix with no usable course keeps continuity alone.
            let reference = lastMatchedDistance
            let matched = await Self.offMainThread {
                Self.match(
                    hikeID: hikeID,
                    in: modelContainer,
                    to: coordinate,
                    near: reference,
                    heading: heading,
                    timestamp: timestamp
                )
            }
            guard let matched, selectionRevision == revision, trackedHikeID == hikeID else { return }
            // The hike's screen may have opened while this was being matched.
            guard !leavesToScreen(source, hikeID: hikeID) else { return }
            // An unmatched fix leaves the reference alone: it says nothing
            // about where along the route the hiker is.
            if let distance = matched.matchedDistance {
                lastMatchedDistance = distance
                // Coverage accrues from here too — this is the feed that
                // keeps a walk honest while the phone is in a pocket.
                let walkRevision = matched.walkRevision
                let completedWalk = walkSession?.recordBackgroundMatch(
                    hikeID: hikeID, distance: distance, accuracy: accuracy, at: timestamp, revision: walkRevision
                ) ?? false
                // A fix that completed the walk is not published: the write
                // below would carry no walk and start a plain follow over the
                // finished panel `walkDidEnd` has just queued.
                if completedWalk { return }
            } else {
                // Off the trail, and the session has to hear it: leaving the
                // route is the boundary an End waits for, and until this the
                // only thing that ever reported one was the detail view's own
                // matcher. A hiker who tapped End, pocketed the phone, left
                // and came back found the first foreground match still
                // refused — the leave had happened where nothing was looking.
                // A rejected fix never gets here, so "off route" still means
                // matched and found off it rather than no usable evidence.
                walkSession?.recordOffRoute(hikeID: hikeID)
            }
            // Both branches, because being back on the line is what re-arms
            // the off-trail reminder — see ``OffTrailWatch``. This is the feed
            // that carries on with the phone in a pocket, which is exactly
            // where a wrong turn is worth hearing about.
            reportRouteDistance(
                hikeID: hikeID,
                offRouteMeters: matched.offRouteMeters,
                at: timestamp
            )
            // A paused walk neither extends the union nor publishes: the
            // widget already says Paused, and a moving dot would contradict it.
            guard walkSession?.publishes(hikeID: hikeID) ?? true else { return }
            updateStoredLiveFix(
                matched.fix,
                input: matched.input,
                elevation: matched.elevation,
                walk: walkSession?.payload(for: hikeID)
            )
        }
    }

    /// Releases the in-flight matching handle, whichever way it ended.
    /// Sequence-guarded because a newer fix has already stored its own task
    /// there, and clearing that would let a wait resolve on work still running.
    private func finishBackgroundMatch(sequence: UInt64) {
        guard backgroundMatchSequence == sequence else { return }
        backgroundMatchTask = nil
    }

    // MARK: Walks

    /// A selection remembered while a walk held the tracked hike.
    struct DeferredSelection {
        let hike: Hike?
    }

    /// Pins the tracked hike to the one being walked.
    ///
    /// A walk is proposed in the walked hike's own detail view and confirmed
    /// there or by this feed's matches against the tracked hike, so the two
    /// already agree — except after a relaunch, where the tracked
    /// hike was seeded from the *last selection* and the walk restored from
    /// disk is the one a background fix has to be matched against. That is
    /// the relaunch this pin exists for.
    func walkDidStart(hikeID: UUID) {
        walkedHikeID = hikeID
        // Every path, including the common one where the walked hike is
        // already the tracked one: a walk outranks the proximity gate, and
        // the region it would be judged against may well be another trail's
        // — this pins a hike the registered condition need not be for.
        // Starting a walk is the strongest possible evidence that the hiker
        // is at the trail.
        defer { syncMonitoring() }
        guard trackedHikeID != hikeID else { return }
        trackedHikeID = hikeID
        lastMatchedDistance = nil
        lastForegroundPublish = nil
        lastStatusFlipPublish = nil
    }

    /// Releases the pin, clears the walk from the widget, ends the Lock
    /// Screen panel — lingering with `final`, or at once with `nil` — and
    /// applies whatever selection arrived meanwhile.
    ///
    /// - Parameter final: the walk's closing figures, for the panel to show
    ///   for `HikeLiveActivityController.finishedDismissAfter`. `nil` for a
    ///   walk that was abandoned or not kept, which leaves nothing behind
    ///   — the same rule a discarded recording follows.
    func walkDidEnd(final: SharedTrailSnapshot.Walk?) {
        guard let hikeID = walkedHikeID else { return }
        walkedHikeID = nil
        // Releasing the pin puts the proximity gate back in charge, so the
        // decision is re-taken here rather than left until the next fix.
        syncMonitoring()
        // The revision this walk's last write is gated on. Applying the
        // deferred selection bumps it, which is why that now happens inside
        // the completion below and not beside it: done first, it rejected the
        // terminal write and the panel was left on screen with no result on
        // it — or ended at once with nothing, which is what an abandoned walk
        // gets and not what a finished one does.
        let revision = selectionRevision
        updateStoredWalk(nil, hikeID: hikeID) { [weak self] snapshot in
            guard let self else { return }
            // The result is built from what actually landed; the panel comes
            // down either way, since a skipped write is no reason to leave a
            // finished walk on the Lock Screen.
            let finalState = final.flatMap { walk -> HikeActivityAttributes.ContentState? in
                guard var closing = snapshot else { return nil }
                closing.walk = walk
                return .init(following: closing)
            }
            endFollowActivity(
                hikeID: hikeID,
                finalState: finalState,
                dismissAfter: finalState == nil ? nil : HikeLiveActivityController.finishedDismissAfter
            )
            applyDeferredSelection(ifRevisionIs: revision)
        }
    }

    /// Applies a selection remembered while the walk held the tracked hike.
    ///
    /// Dropped rather than applied when the revision has moved on: a newer
    /// selection arrived after the walk released the pin and has already been
    /// applied, and re-applying the remembered one would take the hiker back
    /// to a trail they left.
    private func applyDeferredSelection(ifRevisionIs revision: UInt64) {
        guard let deferred = deferredSelection else { return }
        deferredSelection = nil
        guard selectionRevision == revision else { return }
        hikeSelectionChanged(to: deferred.hike)
    }

    /// Puts a pause or a resume in front of the hiker at once.
    func walkStateDidChange(_ walk: SharedTrailSnapshot.Walk, hikeID: UUID) {
        updateStoredWalk(walk, hikeID: hikeID) { [weak self] snapshot in
            guard let snapshot else { return }
            self?.publishFollowActivity(snapshot)
        }
    }
}

/// The two ends a selection's publication comes to: a trail to draw, or
/// nothing — no selection, or a line of one point or none. In an extension in
/// this same file for the reason the write path below is: the class body is at
/// the limit SwiftLint enforces.
extension BackgroundTrailTracker {
    // MARK: Selection publication

    /// Takes the widget off the trail being left.
    ///
    /// - Parameter clearedSelectionID: the selection this clears for. Not
    ///   necessarily `nil`: a hike with one point or none is also nothing to
    ///   draw, and it is still the selection. Comparing against the id
    ///   captured at the selection rather than against `nil` is what lets
    ///   that case finish — guarding on `trackedHikeID == nil` returned early
    ///   for it, leaving the widget on the *previous* trail (cleared from the
    ///   store but never reloaded), the old basemaps un-invalidated, and
    ///   `selectionPublishTask` non-nil, which shuts off `publishLiveFix` for
    ///   as long as it is selected.
    private func clearSelection(_ clearedSelectionID: UUID?, revision: UInt64) async {
        // Nothing left to be near. Before the guard below, so the condition
        // comes down whether or not the store write lands: a registration for
        // a trail nobody has open is exactly the standing wake this gate
        // exists to end.
        //
        // Skipped outright when the feature is off, because then there is
        // nothing registered to take down and asking costs a
        // `CLLocationManager` and an XPC connection for an answer that cannot
        // be anything else — see ``syncTrailRegion()``.
        //
        // And skipped for a selection since replaced, as registering is: its
        // line is read off the main actor, that read is not cancelled with
        // this publication, and by the time it lands the newer selection may
        // have registered a region of its own (#1232).
        if wantsTrailRegion, !Task.isCancelled, selectionRevision == revision {
            await regionMonitor.setRegion(nil)
        }
        guard await snapshotWriter.clear(ifCurrent: revision),
              selectionRevision == revision,
              trackedHikeID == clearedSelectionID
        else { return }
        await TrailBasemapRenderer.shared.invalidate()
        guard selectionRevision == revision else { return }
        await snapshotWriter.reloadWidget()
    }

    /// Registers the selected trail's region and writes its snapshot.
    private func publishSelection(_ input: HikeRouteInput, revision: UInt64) async {
        guard !Task.isCancelled else { return }
        // Before the snapshot, because it is the cheaper half and the one a
        // *launch* depends on: the region registered here is what the next
        // process asks the system about, instead of asking where the phone
        // is. Off the main actor for the same reason the snapshot is — the
        // enclosing box over a five-hour recording's twenty thousand points is
        // a sort, and the tap that selected the trail has a frame to make.
        //
        // Only while the feature is on, and the whole block is skipped rather
        // than only its `setRegion` call: the condition exists to answer one
        // question — may background matching stand down? — and with the
        // toggle off there is no background matching to stand down.
        // Registering one then buys nothing and costs a standing geofence
        // that survives a force-quit and can relaunch the app. Selecting a
        // trail is not consent to that; the switch in Settings is. The
        // snapshot below is not conditional on any of it — the widget draws
        // the selected trail whatever the toggle says.
        if wantsTrailRegion {
            let region = await Self.offMainThread { TrailRegion(route: input.route.map(\.clCoordinate)) }
            if !Task.isCancelled, selectionRevision == revision, trackedHikeID == input.hikeID {
                await regionMonitor.setRegion(region)
                defaults.set(false, forKey: SettingsKey.trailRegionCleared)
                // The system starts a freshly registered condition at unknown
                // whatever it said about the last one, and so does this.
                regionState = .unknown
                syncMonitoring()
            }
        }
        let snapshot = await Self.buildSnapshotOffMain(from: input, liveFix: nil)
        guard let snapshot,
              !Task.isCancelled,
              selectionRevision == revision,
              trackedHikeID == input.hikeID,
              await snapshotWriter.save(snapshot, ifCurrent: revision),
              selectionRevision == revision,
              trackedHikeID == input.hikeID
        else { return }
        await snapshotWriter.reloadWidget()
        refreshBasemaps(for: snapshot)
    }
}

/// Redrawing the widget's basemaps. In an extension in this same file for
/// the reason the proximity members below are: the class body is at the
/// limit SwiftLint enforces, and everything here is main-actor state on the
/// tracker itself.
extension BackgroundTrailTracker {
    // MARK: Widget basemaps

    /// Re-checks the widget's rendered basemaps against whatever trail is
    /// currently stored, rendering only if they no longer frame it. Called on
    /// every foreground as well as on selection, because rendering needs the
    /// network: a trail selected offline — or one whose images a background
    /// relaunch couldn't produce — gets its map the next time the app is
    /// opened somewhere with a connection.
    ///
    /// The read goes through the writer for the same reason the writes do:
    /// every foreground calls this, and decoding the snapshot is an App Group
    /// file read that has no business on the frame that brought the app back.
    func refreshBasemaps() {
        Task { [weak self] in
            guard let writer = self?.snapshotWriter else { return }
            guard let snapshot = await writer.load(), let self else { return }
            refreshBasemaps(for: snapshot)
        }
    }

    private func refreshBasemaps(for snapshot: SharedTrailSnapshot) {
        // Framed from the same decimated polyline the widget draws, so the
        // rendered region can't disagree with the line drawn over it.
        Task {
            await TrailBasemapRenderer.shared.refreshIfNeeded(
                hikeID: snapshot.hikeID,
                polyline: snapshot.polyline
            )
        }
    }
}

/// The proximity half of the arming decision: what the system says about the
/// region the tracked trail sits in.
///
/// In an extension in this same file for the reason the write path below is:
/// the class body is at the limit SwiftLint enforces, and everything here is
/// main-actor state on the tracker itself. It stays `private` because a
/// `private` member is visible to the whole file.
extension BackgroundTrailTracker {
    // MARK: Proximity

    /// Whether the phone is near enough to the tracked trail for a wake to be
    /// able to buy anything.
    ///
    /// Answers `true` whenever it cannot prove otherwise, and that direction
    /// is the point: the cost of arming wrongly is background wakes, and the
    /// cost of standing down wrongly is a walk that goes unmatched while the
    /// phone is in a pocket. A launch before the system has answered, a trail
    /// too large to fence, a hiker who has never granted Always, a condition
    /// the system has stopped watching — every one of them leaves
    /// ``regionState`` at ``TrailRegionState/unknown``, which arms, so every
    /// one of them behaves exactly as it did before this condition existed.
    private var isNearTrackedTrail: Bool {
        // A walk under way outranks the region question outright. The hiker is
        // on the trail by definition, and this is the feed that keeps their
        // coverage honest while the app is not on screen — see
        // ``handleBackgroundFix(_:)``. It is also the answer for a walk
        // pinned to a hike the registered condition is not for, which
        // ``walkDidStart(hikeID:)`` can do.
        if walkedHikeID != nil { return true }
        return regionState != .outside
    }

    /// Opens the system monitor and takes the proximity decision again with
    /// whatever it has to say.
    ///
    /// Two questions, and they answer different ones. The record is the state
    /// a *previous* process's registration has been accruing — the ordinary
    /// launch, where nothing has changed and the phone has been at home for a
    /// week, and the one that finally stands a leftover registration down. The
    /// event stream is how the crossing that relaunched this process gets
    /// delivered, and how a hiker arriving at the trailhead re-arms matching
    /// with the app closed. That second half is what the box-and-position
    /// draft of this gate could not do on its own: once monitoring is down
    /// there is no feed of the tracker's left to notice anyone approaching, so
    /// it had to borrow positions from feeds that happened to be running.
    /// Here the system is the feed, and it costs no wakes in between.
    ///
    /// Neither question asks CoreLocation for a location, and nothing either
    /// of them returns is written down.
    ///
    /// Detached from `init` rather than awaited in it: opening a `CLMonitor`
    /// suspends, and a launch the system started to hand over one fix has to
    /// get on with that. Until this lands, ``regionState`` is
    /// ``TrailRegionState/unknown`` and monitoring is armed — the same
    /// fail-open direction as everything else here.
    private func startWatchingTrailRegion() {
        queueRegionWork { [weak self] in
            // `startObserving` is idempotent on its own — the monitor keeps
            // one event loop however often it is asked — but `currentState()`
            // is a round trip, and a launch asks for this twice. Checked
            // inside the queued work rather than at the call site so that the
            // first piece has finished setting it before the second looks.
            guard let self, !isWatchingTrailRegion else { return }
            isWatchingTrailRegion = true
            await regionMonitor.startObserving { [weak self] state in
                self?.regionStateChanged(to: state)
            }
            regionStateChanged(to: await regionMonitor.currentState())
        }
    }

    /// Runs region work after whatever region work is already in flight.
    ///
    /// One at a time and in the order asked for. Not cancellation: the piece
    /// being replaced is a registration or a removal, and a half-applied one
    /// is the state this gate has no name for — `clearTrailRegion()` would
    /// leave the condition registered and the "cleared" flag unwritten, which
    /// reads on the next launch as a region to ask about that nothing will
    /// answer. Letting it finish costs one round trip; cancelling it costs
    /// the invariant.
    private func queueRegionWork(_ work: @escaping @MainActor @Sendable () async -> Void) {
        let previous = regionWatchTask
        regionWatchTask = Task {
            await previous?.value
            await work()
        }
    }

    /// Waits for the launch to have asked the system where the phone is.
    ///
    /// A test seam, in the same spirit as ``waitForSelectionPublish()``.
    /// Nothing in the app waits for this — arming is idempotent and the gate
    /// is armed until it lands — but a test asserting on the decision has to
    /// know the answer it turns on has arrived.
    ///
    /// The whole chain, not the last link: each piece awaits the one before
    /// it, so awaiting the newest waits for all of them. Before that it waited
    /// on whichever task had been assigned last, which on a launch that asks
    /// twice is not the one still doing the work.
    func waitForTrailRegionWatch() async {
        await regionWatchTask?.value
    }

    /// Applies an answer the system reported, and re-takes the decision that
    /// turns on it.
    ///
    /// Guarded on a change because both sources deliver the state a launch has
    /// already read: the pending event that relaunched the process and the
    /// record it is recorded in say the same thing, and arming is idempotent
    /// but does not need saying twice.
    private func regionStateChanged(to state: TrailRegionState) {
        guard regionState != state else { return }
        regionState = state
        syncMonitoring()
    }
}

/// The App Group write path shared by both feeds. In an extension rather
/// than in the class body only because a type this size has to be split
/// somewhere; everything here is main-actor state on the tracker itself.
extension BackgroundTrailTracker {
    // MARK: Shared write path

    /// Updates just the live-fix portion of the stored snapshot, off the main
    /// actor, in the order the fixes arrived.
    ///
    /// The caller has already reduced its `Hike` to values and computed the
    /// elevation summary from a profile it holds, so the rebuild below doesn't
    /// repeat that O(route points) work. What is left — reading the stored
    /// snapshot, decimating the route when the trail changed, encoding, and
    /// the atomic App Group write — is disk and arithmetic, and belongs off
    /// the frame.
    ///
    /// Ordering is by construction rather than by luck, and the construction is
    /// ``onFixPublishChain(_:)`` — the handle is assigned synchronously on the
    /// main actor, which serializes these calls, and every publication awaits
    /// the one it replaced before touching the store. ``SnapshotWriter`` alone
    /// would not be enough: an actor grants mutual exclusion but says nothing
    /// about the order suspended callers resume in, so two fixes could commit
    /// backwards and leave the widget showing the older one for as long as the
    /// hiker kept to the same on/off-route status.
    private func updateStoredLiveFix(
        _ fix: SharedTrailSnapshot.LiveFix?,
        input: HikeRouteInput,
        elevation: SnapshotElevation,
        walk: SharedTrailSnapshot.Walk?
    ) {
        onFixPublishChain { tracker, revision in
            guard let write = await tracker.snapshotWriter.applyLiveFix(
                fix,
                input: input,
                elevation: elevation,
                walk: walk,
                ifCurrent: revision
            ),
                tracker.selectionRevision == revision
            else { return }
            await tracker.snapshotWriter.reloadWidget()
            tracker.publishFollowActivity(write.snapshot)
            // Only when the trail itself changed. A moving position needs no
            // new basemap — that's the whole reason images are affordable here.
            if write.isNewTrail { tracker.refreshBasemaps(for: write.snapshot) }
        }
    }

    /// Replaces just the walk portion of the stored snapshot — a pause, a
    /// resume, an end — leaving the fix and the trail as they are, and hands
    /// what landed to `then` on the same chain the fixes ride.
    ///
    /// The status-change bypass for a walk, in effect: the widget is redrawn
    /// and the Lock Screen offered the new run state at once, through the
    /// same funnel a fix goes through, so a Paused that arrives between two
    /// fixes cannot be overwritten by the earlier of them landing late.
    ///
    /// - Parameter completion: handed what landed, or `nil` for a write the
    ///   store skipped — a snapshot for another trail, or a selection that
    ///   arrived while this was in flight. Called either way, because the end
    ///   of a walk has work that has to happen whether or not the widget took
    ///   the write: see ``walkDidEnd(final:)``.
    func updateStoredWalk(
        _ walk: SharedTrailSnapshot.Walk?,
        hikeID: UUID,
        then completion: @escaping @MainActor (SharedTrailSnapshot?) -> Void = { _ in /* no-op default */ }
    ) {
        onFixPublishChain { tracker, revision in
            var written: SharedTrailSnapshot?
            if let snapshot = await tracker.snapshotWriter.applyWalk(
                walk,
                hikeID: hikeID,
                ifCurrent: revision
            ), tracker.selectionRevision == revision {
                await tracker.snapshotWriter.reloadWidget()
                written = snapshot
            }
            completion(written)
        }
    }

    /// Queues one App Group write behind everything the live-fix chain already
    /// has in flight, and hands the publication the selection revision it was
    /// queued against.
    ///
    /// This is the ordering both writers depend on, in one place rather than
    /// two. Three things happen before the hop and all three are load-bearing:
    /// the revision is read **now**, so a selection that changes while this
    /// waits is detectable rather than invisible; the two handles are captured
    /// **now**, so the queue is the one that existed at the call rather than
    /// whatever it has become by the time this resumes; and the sequence is
    /// bumped **now**, so the handle this call installs is the only one
    /// ``finishFixPublish(sequence:)`` will release.
    ///
    /// The second handle is the one that is easy to leave out. A selection
    /// publication writes the whole trail, so a fix landing before it would
    /// simply be overwritten by that trail's own snapshot, which carries none.
    /// ``publishLiveFix(hike:profile:match:line:walk:)`` refuses outright while one
    /// is in flight; the background feed cannot refuse, so it queues behind it
    /// instead.
    ///
    /// The tracker is handed back rather than captured, and the publication
    /// runs only if it is still here: a write chained behind a tracker that
    /// has gone is a write nothing is waiting for.
    private func onFixPublishChain(
        _ publish: @escaping @MainActor @Sendable (BackgroundTrailTracker, UInt64) async -> Void
    ) {
        let revision = selectionRevision
        let previous = fixPublishTask
        let pendingSelection = selectionPublishTask
        fixPublishSequence &+= 1
        let sequence = fixPublishSequence
        fixPublishTask = Task { [weak self] in
            defer { self?.finishFixPublish(sequence: sequence) }
            await previous?.value
            await pendingSelection?.value
            guard let self else { return }
            await publish(self, revision)
        }
    }

    /// Releases the in-flight write handle, whichever way it ended. Guarded
    /// for the same reason ``finishBackgroundMatch(sequence:)`` is.
    private func finishFixPublish(sequence: UInt64) {
        guard fixPublishSequence == sequence else { return }
        fixPublishTask = nil
    }

    /// Waits for everything the live-fix feed currently has in flight: a
    /// background fix still being matched, and the App Group write behind it.
    ///
    /// Two stages rather than one because matching *enqueues* the write, so a
    /// single wait would resolve before the store had been touched. Each stage
    /// is bounded by its own sequence for the reason
    /// ``waitForSelectionPublish()`` documents: a handle left behind by some
    /// future path that forgets to release it is a stale flag rather than a
    /// spin.
    ///
    /// A test seam. Nothing in the app waits for a fix to land — the widget
    /// reads whatever is there whenever WidgetKit asks — but a test asserting
    /// on the store has to know the write it provoked has happened.
    func waitForLiveFixPublish() async {
        var awaitedMatch: UInt64?
        while let task = backgroundMatchTask, awaitedMatch != backgroundMatchSequence {
            awaitedMatch = backgroundMatchSequence
            await task.value
        }
        var awaitedWrite: UInt64?
        while let task = fixPublishTask, awaitedWrite != fixPublishSequence {
            awaitedWrite = fixPublishSequence
            await task.value
        }
    }
}

extension BackgroundTrailTracker: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        onMainActor { [weak self] in self?.handleBackgroundFix(location) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Read back from the injected monitor rather than from the manager
        // handed in: they are the same object in the app, and only the former
        // is something a test can decide the answer for.
        onMainActor { [weak self] in self?.authorizationChanged() }
    }

    /// Arms monitoring the moment Always is granted — the grant arrives long
    /// after `setEnabled(true)` asked for it, because the user has to leave
    /// the app and answer a system prompt in between — and stands it down
    /// again if the grant is later taken away in Settings.
    ///
    /// The region follows the same grant: `CLMonitor` needs Always, so the
    /// launch that asked for it registered nothing, and this is where that
    /// becomes possible.
    private func authorizationChanged() {
        syncMonitoring()
        syncTrailRegion()
    }
}

// MARK: - The arming decision, and who is allowed to be armed

// An extension because the class above is at its `type_body_length` limit;
// same file, so nothing had to be opened up to reach its members. Everything
// here is one question — should this app be registered for background
// location, and may it register a region to help decide? — which is why the
// four conditions behind it sit together rather than beside the state they
// read.
extension BackgroundTrailTracker {
    // MARK: The settings toggle

    /// Turns background tracking on or off, and says what came of it.
    ///
    /// `@discardableResult` for the one caller that has nothing to do with the
    /// answer — turning the feature *off* always settles — rather than as an
    /// invitation to ignore it. The switch in Settings is the caller that must
    /// read it: see ``BackgroundTrackingOutcome``.
    @discardableResult func setEnabled(_ enabled: Bool) -> BackgroundTrackingOutcome {
        guard enabled else {
            monitor.stopSignificantLocationUpdates()
            // A registered condition outlives the process that added it, so
            // turning the feature off has to *remove* it rather than merely
            // stop arming on what it says. Without this the switch left a
            // standing geofence — and the background launches it buys — behind
            // a feature the hiker had turned off, which is the one thing a
            // switch like this must not do.
            clearTrailRegion()
            return .settled
        }
        if monitor.isAlwaysAuthorized {
            syncMonitoring(trackingEnabled: true)
            // The watch, but not the condition: the region is registered by a
            // selection, and the selection that would have registered this one
            // happened while the feature was off. The next one re-registers
            // it, and so does the next launch, which restores the stored
            // selection. Until then the gate reads `unknown` and arms, which
            // is the fail-open direction everything else here takes.
            defaults.set(false, forKey: SettingsKey.trailRegionCleared)
            startWatchingTrailRegion()
            return .settled
        }
        // Denied or restricted: nothing to ask and nothing to start — which
        // used to be the end of it, and is now the one thing this method
        // exists to be able to say.
        guard monitor.canRequestAlwaysAccess else { return .needsSettings }
        // Asked for even with no hike selected: the toggle is a standing
        // preference, and the grant is a trip out of the app the user
        // shouldn't have to make again the moment they pick a trail. The
        // answer arrives at `authorizationChanged()`.
        monitor.requestAlwaysAccess()
        return .awaitingPrompt
    }

    /// Brings monitoring in line with the one condition under which it is
    /// worth having armed.
    ///
    /// Three conditions, not two: the selection belongs here as much as the
    /// toggle and the authorization do. Armed without a hike, every
    /// significant change — one every few hundred metres of driving — wakes
    /// or relaunches the app only for `handleBackgroundFix` to return at its
    /// `trackedHikeID` guard, having already paid for the launch. A long
    /// drive's worth of those is precisely the usage iOS's periodic
    /// background-location reminder exists to surface, so an idle armed feed
    /// costs the user prompts as well as battery.
    ///
    /// Every arming site goes through here rather than calling the monitor
    /// directly, so the condition can't drift apart between them — the bug
    /// this replaces was three `start` sites agreeing with each other and
    /// none of them agreeing with the fix handler. Both calls are idempotent,
    /// so re-stating the state monitoring is already in is free.
    ///
    /// - Parameter trackingEnabled: the settings toggle's value. `setEnabled`
    ///   passes its own argument, so arming doesn't depend on whether the
    ///   `@AppStorage` binding behind the switch has written the new value yet.
    private func syncMonitoring(trackingEnabled: Bool) {
        if trackingEnabled, monitor.isAlwaysAuthorized, trackedHikeID != nil, isNearTrackedTrail {
            monitor.startSignificantLocationUpdates()
        } else {
            monitor.stopSignificantLocationUpdates()
        }
    }

    /// The same, for the callers with no toggle value in hand — a launch, an
    /// authorization change, a selection — which read the stored one.
    private func syncMonitoring() {
        syncMonitoring(trackingEnabled: isTrackingEnabled)
    }

    /// The settings toggle, as stored. Read rather than held so that a change
    /// made in Settings is in force at the next question rather than at the
    /// next launch.
    private var isTrackingEnabled: Bool {
        defaults.isOn(.backgroundTracking)
    }

    /// Whether a region is worth having registered at all.
    ///
    /// Both halves, because either one alone makes the condition useless: with
    /// the toggle off nothing would ever arm on the answer, and without Always
    /// `CLMonitor` cannot produce one. Registering anyway leaves a standing
    /// geofence that nothing reads, nothing removes, and the system will still
    /// relaunch this app for.
    private var wantsTrailRegion: Bool {
        isTrackingEnabled && monitor.isAlwaysAuthorized
    }

    /// Brings the registered region — and the watch on it — in line with the
    /// settings toggle.
    ///
    /// The *down* half is the load-bearing one here, exactly as it is in
    /// ``syncMonitoring()``, and for the same reason: a condition added to a
    /// `CLMonitor` persists until it is removed, so it outlives the process
    /// that added it and can relaunch this app. Nothing about it is written
    /// down by this app, so CoreLocation's own store is the only record that
    /// one exists, and a launch is the only place one left behind by a build
    /// that registered it regardless of the toggle can be taken away.
    ///
    /// It asks once and remembers that it has. With the toggle off there is
    /// nothing left to remove afterwards — turning the feature off clears the
    /// condition where it is turned off, in ``setEnabled(_:)`` — and opening a
    /// monitor to ask costs a `CLLocationManager` and an XPC connection for an
    /// answer that cannot be anything else. So the steady state for a hiker
    /// who does not use Background Trail Tracking is a launch that touches
    /// `CLMonitor` not at all.
    func syncTrailRegion() {
        guard wantsTrailRegion else {
            clearTrailRegionIfNotAlreadyCleared()
            return
        }
        startWatchingTrailRegion()
    }

    /// Removes the registered condition and stops treating the system as a
    /// source of proximity answers.
    ///
    /// ``TrailRegionState/unknown`` rather than leaving the last answer in
    /// place: with nothing registered the system has nothing to say, and
    /// unknown is both the honest value and the one that arms — which is what
    /// keeps turning the feature off from *also* quietly turning the gate
    /// against a hiker who turns it back on.
    func clearTrailRegion() {
        regionState = .unknown
        queueRegionWork { [weak self] in
            guard let self else { return }
            // Re-read rather than trusted from the call site: a launch queues
            // this twice and the flag is only written at the end of the first,
            // so the caller's answer is stale by the time this runs. Without
            // the re-read the second removal is a wasted round trip against a
            // condition that is already gone.
            guard !defaults.bool(forKey: SettingsKey.trailRegionCleared) else { return }
            await regionMonitor.setRegion(nil)
            defaults.set(true, forKey: SettingsKey.trailRegionCleared)
        }
    }

    private func clearTrailRegionIfNotAlreadyCleared() {
        guard !defaults.bool(forKey: SettingsKey.trailRegionCleared) else { return }
        clearTrailRegion()
    }
}
