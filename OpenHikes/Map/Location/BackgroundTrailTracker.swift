//
//  BackgroundTrailTracker.swift
//  OpenHikes
//
//  Keeps the widget's trail snapshot fresh from the hike screen's follow
//  loop, the map's location, junction warnings and significant location
//  changes, which can relaunch the app.
//
//  A location manager apart from ``LocationManager``'s, because this one asks
//  for Always access, and only once Background Trail Tracking is turned on. Its
//  start and stop reach CoreLocation through
//  ``SignificantLocationRegistration``.
//
//  Monitoring is armed only while it has something to do: see
//  ``syncMonitoring(trackingEnabled:)``.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared
import SwiftData

/// The slice of `CLLocationManager` this tracker uses: authorization, and
/// significant-change delivery. Injected so a suite can drive a background
/// relaunch, which has no state in memory.
///
/// The names are its own because neither `.authorizedAlways` nor the
/// significant-change API exists on every platform the sources guard for. The
/// guards are in `SignificantLocationMonitor+CoreLocation.swift`.
protocol SignificantLocationMonitor: AnyObject {
    var isAlwaysAuthorized: Bool { get }
    /// Whether asking could still get Always access: it is neither granted nor
    /// refused.
    var canRequestAlwaysAccess: Bool { get }

    var monitorDelegate: CLLocationManagerDelegate? { get set }

    func requestAlwaysAccess()
    func startSignificantLocationUpdates()
    func stopSignificantLocationUpdates()
}

@Observable
final class BackgroundTrailTracker: NSObject {
    private let monitor: any SignificantLocationMonitor
    /// Says whether the phone is near the tracked trail.
    private let regionMonitor: any TrailRegionMonitor
    /// What the system last said about the region. In memory only: a launch
    /// asks again, and no position is ever stored.
    private var regionState: TrailRegionState = .unknown
    /// Registering, removing and asking about the region, in order. Queued and
    /// not cancelled: a removal stopped half way would leave the condition
    /// registered and the cleared flag unwritten.
    private let regionWork = TaskChain()
    /// Whether the system is being watched. Never reset: the monitor keeps one
    /// event loop for the life of the process, and `clearTrailRegion()` takes
    /// down only the condition.
    private var isWatchingTrailRegion = false
    private let defaults: UserDefaults
    /// The Lock Screen, where a followed trail is shown too. `nil` where
    /// ActivityKit must not be reached, as in a suite.
    let liveActivityController: HikeLiveActivityController?
    /// Injected so that a suite can step past a throttle.
    let clock: @Sendable () -> Date
    private let container: ModelContainer
    /// Where the selected hike's line is read, off the main actor.
    let lines: SelectedLine
    private let basemaps: TrailBasemapRenderer
    /// The line the selection's snapshot was published from, watched so that a
    /// line written under the same hike is published too.
    var followedLine: FollowedLine?
    /// The hike background fixes are matched against: the walked one while a
    /// walk is under way, otherwise the selection. Seeded from
    /// `SettingsKey.lastSelectedHikeID`, because a background relaunch has no
    /// selection in memory. Changed through ``track(_:)`` alone.
    private(set) var trackedHikeID: UUID?
    /// The hike being walked, which outranks the selection until the walk ends.
    private(set) var walkedHikeID: UUID?
    /// The selection a walk holds back, applied when it ends: the one its start
    /// replaced, or a newer one. A box, because "nothing selected" and "nothing
    /// held back" are different answers.
    private var deferredSelection: DeferredSelection?
    /// How the hike held back is found again. A suite replaces it with one that
    /// throws.
    @ObservationIgnored var fetchSelectedHike: (ModelContext, UUID) throws -> Hike? = TrailWalkSession.fetchHike(in:id:)
    /// Where a background match's coverage goes. Weak, because the session
    /// holds this tracker.
    weak var walkSession: TrailWalkSession?
    private var selectionPublishTask: Task<Void, Never>?
    let selectionGeneration: SelectionGeneration
    /// Shared with the launch sweep, so that a pinned trail's write is ordered
    /// with this feed's.
    let snapshotWriter: SnapshotWriter

    /// Background fixes being matched, one at a time: each is matched from
    /// ``lastMatchedDistance``, which the one before it writes.
    private let backgroundMatches = TaskChain()

    /// The last fix matched, and the screens matching fixes themselves, for
    /// `BackgroundTrailTracker+Moves.swift`.
    @ObservationIgnored var lastMatchedFix: MatchedFix?
    @ObservationIgnored var screenFeeds: [UUID: ScreenFeed] = [:]

    /// The live-fix and walk writes to the App Group, in order: see
    /// ``queueFixWrite(_:)``.
    private let fixWrites = TaskChain()

    /// Where along the route a fix was last matched, which the next background
    /// match continues from, so that noise on a loop or a switchback cannot
    /// make it jump. Stored, because a background relaunch starts with nothing
    /// in memory.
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

    /// When `publishLiveFix` last wrote: once per `foregroundPublishInterval`,
    /// or at once when the hiker leaves or rejoins the trail. WidgetKit
    /// throttles a widget that overruns its daily reload budget.
    private var lastForegroundPublish: (date: Date, wasOnRoute: Bool)?
    private static let foregroundPublishInterval: TimeInterval = 45

    /// When such a change last bypassed the interval.
    private var lastStatusFlipPublish: Date?
    /// The least time between two bypasses. Without it, GPS noise around the
    /// threshold would spend the reload budget on every fix.
    private static let statusFlipInterval: TimeInterval = 30

    /// How far off the trail counts as having left it: wider than the follow
    /// threshold, so that a fix hovering around that is no change. Coming back
    /// takes the plain threshold.
    private static let offRouteExitHysteresisMultiplier: Double = 1.5
    private static let offRouteExitMeters = RouteProfile.followMatchThresholdMeters * offRouteExitHysteresisMultiplier

    /// - Parameters:
    ///   - widgetReload: the redraw seam. A suite counts its calls, so a call
    ///     site that goes to `WidgetCenter` directly, past the recording gate,
    ///     fails a test.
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
        lines: SelectedLine = SelectedLine(),
        basemaps: TrailBasemapRenderer = .shared
    ) {
        let initialGeneration = SelectionGeneration()
        self.container = container
        self.lines = lines
        self.basemaps = basemaps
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
        // Standing down matters here as much as arming: a registration outlives
        // the process that made it, so a launch is where one left behind is
        // cancelled.
        syncMonitoring()
        syncTrailRegion()
    }

    // MARK: Selection

    /// Called when the selected hike changes. Reads the hike's values here and
    /// does the rest off the main actor, so that a long route does not take the
    /// tap's frame.
    func hikeSelectionChanged(to hike: Hike?) {
        // A walk holds the tracked hike, the widget and the Lock Screen until
        // it ends.
        if walkedHikeID != nil {
            deferredSelection = DeferredSelection(hikeID: hike?.id)
            // A write to the line being left must not be announced over the
            // selection applied at the end.
            followedLine = nil
            return
        }
        // One still waiting for a walk's last write is older than this.
        deferredSelection = nil
        // Before the id changes, so that the activity ended is the one for the
        // trail being left.
        if hike?.id != trackedHikeID { endFollowActivity(hikeID: nil) }
        track(hike?.id)
        // Deselecting is what stands monitoring down: the settings switch stays
        // on across it.
        syncMonitoring()
        let revision = selectionGeneration.current

        // The line is read once, off the main actor, and its points are counted
        // when it lands: counting them here would decode the whole `route`.
        followedLine = hike.map(followLine(of:))
        let line = followedLine?.read
        let columns = hike.map(HikeRouteInput.init(columnsOf:))
        selectionPublishTask = Task { [weak self] in
            defer { self?.finishSelectionPublish(revision: revision) }
            guard let input = await Self.selectionInput(columns, reading: line) else {
                guard await self?.keepsTrail(of: columns, after: line, revision: revision) == false else { return }
                await self?.clearSelection(revision: revision)
                return
            }
            await self?.publishSelection(input, revision: revision)
        }
    }

    /// Tracks a hike, or none. Everything under way for the last one is late
    /// from here.
    private func track(_ hikeID: UUID?) {
        trackedHikeID = hikeID
        // The last answer was about the trail being left.
        regionState = .unknown
        lastMatchedDistance = nil
        lastForegroundPublish = nil
        lastStatusFlipPublish = nil
        selectionGeneration.raise()
        selectionPublishTask?.cancel()
        // Let go of here, because `finishSelectionPublish(revision:)` is late
        // by now, and a walk's start stores no publication of its own.
        selectionPublishTask = nil
    }

    /// Lets go of a publication's handle, on every way out of it:
    /// `publishLiveFix` writes nothing while one is held. A late one leaves the
    /// handle alone, which can be a newer publication's.
    private func finishSelectionPublish(revision: UInt64) {
        guard selectionGeneration.matches(revision) else { return }
        selectionPublishTask = nil
    }

    /// Whether a selection publication is still in flight. For the suites.
    var isPublishingSelection: Bool { selectionPublishTask != nil }

    /// Waits for the latest selection publication, so that the first live fix
    /// is not overwritten by the trail's initial snapshot.
    ///
    /// Loops, because a selection that arrives meanwhile cancels the task being
    /// awaited, which then returns almost at once. The revision bounds the
    /// loop: a finished task at an unchanged revision ends the wait.
    func waitForSelectionPublish() async {
        var awaitedRevision: UInt64?
        while let task = selectionPublishTask, awaitedRevision != selectionGeneration.current {
            awaitedRevision = selectionGeneration.current
            await task.value
        }
    }

    // MARK: Foreground feed

    /// Called by the hike screen's follow loop with each fix. Throttled: most
    /// calls write nothing.
    ///
    /// - Parameter match: the fix's nearest point on the route, however far
    ///   off, or `nil` for a fix that could not be matched. Its coordinate is
    ///   published as it is, never read back from its distance: across a pause,
    ///   a distance can name the far end of the drive.
    /// - Parameter line: the line `profile` was built from, with its stored
    ///   length, as the screen read them: see ``liveFixInput(of:line:)``.
    /// - Parameter walk: what the walk along this hike has recorded, or `nil`
    ///   without one.
    /// - Parameter timestamp: when the fix came, or `nil` for one that came now.
    func publishLiveFix(
        hike: Hike,
        profile: RouteProfile,
        match: (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)?,
        line: SelectedLine.Line? = nil,
        walk: SharedTrailSnapshot.Walk? = nil,
        at timestamp: Date? = nil
    ) {
        // The hike's screen waits for the publication itself. This is for any
        // other caller, whose next fix tries again.
        guard hike.id == trackedHikeID, selectionPublishTask == nil else { return }

        let now = clock()
        // Ahead of the throttle, which is the widget's and not the reminder's:
        // the off-trail dwell runs from the first fix past its threshold, and
        // rejoining re-arms it.
        walkSession?.recordRouteDistance(hikeID: hike.id, offRouteMeters: match?.offRouteMeters, at: now)
        // The widget's trail would be rebuilt from a line that was never read.
        if let line, line.route.count < 2 { return }

        let wasOnRoute = lastForegroundPublish?.wasOnRoute ?? false
        let threshold = wasOnRoute ? Self.offRouteExitMeters : RouteProfile.followMatchThresholdMeters
        let isOnRoute = (match?.offRouteMeters).map { $0 <= threshold } ?? false

        if let last = lastForegroundPublish {
            let intervalElapsed = now.timeIntervalSince(last.date) >= Self.foregroundPublishInterval
            let flipped = isOnRoute != last.wasOnRoute
            let flipAllowed = flipped
                && (lastStatusFlipPublish.map { now.timeIntervalSince($0) >= Self.statusFlipInterval } ?? true)
            guard intervalElapsed || flipAllowed else { return }
            if flipAllowed { lastStatusFlipPublish = now }
        }
        lastForegroundPublish = (now, isOnRoute)

        // Values, because a `Hike` cannot leave the main actor.
        let input = Self.liveFixInput(of: hike, line: line)
        guard isOnRoute, let match else {
            updateStoredLiveFix(nil, input: input, elevation: SnapshotElevation(profile), walk: walk)
            return
        }
        lastMatchedDistance = match.distanceAlongRoute
        updateStoredLiveFix(
            Self.liveFix(at: match, on: profile, timestamp: timestamp ?? now),
            input: input,
            elevation: SnapshotElevation(profile),
            walk: walk
        )
    }

    // MARK: Background feed

    /// Matches a fix against the tracked hike and publishes it: a significant
    /// change, or a move the map or the junction warnings noticed.
    ///
    /// Only the policy check runs on the main actor. A relaunched process has
    /// no profile in memory, so the match reads the hike and builds one, over
    /// every point of its route.
    ///
    /// Ask whether the feed needs its last fix only when the movement
    /// filter would otherwise discard it.
    func handleBackgroundFix(
        _ location: CLLocation,
        from source: FixSource = .significantChange,
        keepLast: () -> Bool = { false }
    ) {
        guard isMatchable(location) else { return }
        // Before the match: a hiker off the trail matches nothing, and an
        // abandoned walk still has to end with the app in the background.
        walkSession?.endIfAbandoned()
        // A fix in flight when the trail was deselected still arrives.
        guard let hikeID = trackedHikeID else { return }
        guard takes(location, from: source, for: hikeID, keepLast: keepLast) else { return }

        let modelContainer = container
        let coordinate = location.coordinate
        let accuracy = location.horizontalAccuracy
        let heading = LocationFixPolicy.course(of: location)
        let takenAt = location.timestamp
        let revision = selectionGeneration.current
        backgroundMatches.append { [weak self] in
            guard let self, selectionGeneration.matches(revision) else { return }
            let reference = lastMatchedDistance
            let matched = await Self.offMainThread {
                Self.match(
                    hikeID: hikeID,
                    in: modelContainer,
                    to: coordinate,
                    near: reference,
                    heading: heading,
                    timestamp: takenAt
                )
            }
            guard let matched, selectionGeneration.matches(revision) else { return }
            // The hike's screen may have opened while this was being matched.
            guard canUse(source, for: hikeID, at: takenAt) else { return }
            // An unmatched fix says nothing about where along the route the
            // hiker is.
            if let distance = matched.fix?.distanceAlongRouteMeters {
                lastMatchedDistance = distance
                let completedWalk = walkSession?.recordBackgroundMatch(
                    hikeID: hikeID, distance: distance, accuracy: accuracy, at: takenAt, revision: matched.walkRevision
                ) ?? false
                // A fix that completed the walk is not published: it would
                // carry no walk, and start a plain follow over the finished
                // panel.
                if completedWalk { return }
            } else {
                // Leaving the route re-arms a walk's start after an End, and
                // can happen with the phone in a pocket.
                walkSession?.recordOffRoute(hikeID: hikeID)
            }
            // The match can have taken up a walk the launch could not read,
            // along another trail than the one this fix is on.
            guard selectionGeneration.matches(revision) else { return }
            walkSession?.recordRouteDistance(
                hikeID: hikeID,
                offRouteMeters: matched.offRouteMeters,
                at: takenAt
            )
            // A moving dot would contradict the widget's Paused.
            guard walkSession?.publishes(hikeID: hikeID) ?? true else { return }
            updateStoredLiveFix(
                matched.fix,
                input: matched.input,
                elevation: matched.elevation,
                walk: walkSession?.payload(for: hikeID)
            )
        }
    }

    // MARK: Walks

    /// By id, because that is all a launch has of the selection, and so that a
    /// hike deleted during the walk is not kept.
    struct DeferredSelection {
        let hikeID: UUID?
    }

    /// Pins the tracked hike to the one being walked. The two differ after a
    /// relaunch, where the tracked hike was seeded from the last selection and
    /// the walk was restored from disk.
    func walkDidStart(hikeID: UUID) {
        walkedHikeID = hikeID
        // On every path: a walk outranks the proximity gate, and the registered
        // region may be another trail's.
        defer { syncMonitoring() }
        // Usually the selected hike, whose publication may be under way.
        guard trackedHikeID != hikeID else { return }
        // With a selection waiting, the trail replaced is only that of a walk
        // that has just ended.
        if deferredSelection == nil { deferredSelection = DeferredSelection(hikeID: trackedHikeID) }
        track(hikeID)
    }

    /// The walk a launch passed over may own the selected snapshot. Its
    /// replacement can be paused, with no live fix coming to publish it.
    func publishRestoredWalk(on hike: Hike) {
        let columns = HikeRouteInput(columnsOf: hike)
        let line = lines.read(of: hike)
        queueFixWrite { tracker, revision in
            guard let input = await Self.selectionInput(columns, reading: line),
                  var snapshot = await Self.buildSnapshotOffMain(from: input, liveFix: nil),
                  let walk = tracker.walkSession?.payload(for: columns.hikeID) else { return }
            snapshot.walk = walk
            guard await tracker.snapshotWriter.save(snapshot, ifCurrent: revision) else { return }
            await tracker.snapshotWriter.reloadWidget()
            tracker.refreshBasemaps(for: snapshot)
        }
    }

    /// Releases the pin, clears the walk from the widget, ends the Lock Screen
    /// panel and applies the selection held back.
    ///
    /// - Parameter final: the walk's closing figures, which the panel shows for
    ///   `HikeLiveActivityController.finishedDismissAfter`. `nil` for a walk
    ///   abandoned or not kept, which leaves nothing.
    func walkDidEnd(final: SharedTrailSnapshot.Walk?) {
        guard let hikeID = walkedHikeID else {
            // The launch closed a walk it never took up. The panel is one an
            // earlier launch left, and so is the trail on the widget.
            liveActivityController?.endUnowned(.following)
            restoreSelectionAfterLaunch()
            return
        }
        walkedHikeID = nil
        // The proximity gate decides again from here.
        syncMonitoring()
        updateStoredWalk(nil, hikeID: hikeID) { [weak self] snapshot in
            guard let self else { return }
            // The panel comes down whether or not the write landed.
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
            // Not before: a selection takes the panel down without the closing
            // figures.
            applyDeferredSelection()
        }
    }

    /// A missing hike's panel was already handled by ID. Refreshing the
    /// widget must leave another hike's panel alone.
    func restoreSelectionAfterLaunch() {
        guard walkedHikeID == nil else { return }
        deferredSelection = DeferredSelection(hikeID: trackedHikeID)
        applyDeferredSelection()
    }

    /// With another walk under way by now, the selection waits for that one.
    private func applyDeferredSelection() {
        guard walkedHikeID == nil, let held = deferredSelection else { return }
        do {
            hikeSelectionChanged(to: try held.hikeID.flatMap { try fetchSelectedHike(container.mainContext, $0) })
        } catch {
            // Unread is not gone. Tracked by its id, as at a launch: the next
            // fix puts its trail on the widget. No region gates that fix, as
            // the one registered can be another trail's.
            deferredSelection = nil
            track(held.hikeID)
            clearTrailRegion()
            syncMonitoring()
        }
    }

    /// Shows a pause or a resume on the widget and the Lock Screen at once.
    func walkStateDidChange(_ walk: SharedTrailSnapshot.Walk, hikeID: UUID) {
        // A junction fix waiting to be matched across a pause will be refused.
        // It must not suppress the first fix after Resume either.
        if case .junction = lastMatchedFix?.source { lastMatchedFix = nil }
        updateStoredWalk(walk, hikeID: hikeID) { [weak self] snapshot in
            guard let snapshot else { return }
            self?.publishFollowActivity(snapshot)
        }
    }
}

extension BackgroundTrailTracker {
    // MARK: Selection publication

    /// Takes the widget off the trail being left: for no selection, and for a
    /// hike with one point or none, which is nothing to draw.
    private func clearSelection(revision: UInt64) async {
        // Before the guard, so that the condition comes down whether or not the
        // store write lands. Not with the feature off, when none is registered,
        // and not for a selection since replaced: the newer one may have
        // registered a region of its own.
        if wantsTrailRegion, !Task.isCancelled, selectionGeneration.matches(revision) {
            await regionMonitor.setRegion(nil)
        }
        guard await snapshotWriter.clear(ifCurrent: revision),
              selectionGeneration.matches(revision)
        else { return }
        await basemaps.invalidate()
        guard selectionGeneration.matches(revision) else { return }
        await snapshotWriter.reloadWidget()
    }

    /// Registers the selected trail's region and writes its snapshot.
    private func publishSelection(_ input: HikeRouteInput, revision: UInt64) async {
        guard !Task.isCancelled else { return }
        // Only while the feature is on: a condition survives a force-quit and
        // can relaunch the app, and selecting a trail is not consent to that.
        // Off the main actor, because the box over a long recording sorts every
        // point.
        if wantsTrailRegion {
            let region = await Self.offMainThread { TrailRegion(route: input.route.map(\.clCoordinate)) }
            if !Task.isCancelled, selectionGeneration.matches(revision) {
                await regionMonitor.setRegion(region)
                defaults.set(false, forKey: SettingsKey.trailRegionCleared)
                // A new condition starts at unknown, whatever was said of the
                // last.
                regionState = .unknown
                syncMonitoring()
            }
        }
        let snapshot = await Self.buildSnapshotOffMain(from: input, liveFix: nil)
        guard let snapshot,
              !Task.isCancelled,
              await snapshotWriter.save(snapshot, ifCurrent: revision),
              selectionGeneration.matches(revision)
        else { return }
        await snapshotWriter.reloadWidget()
        refreshBasemaps(for: snapshot)
    }
}

extension BackgroundTrailTracker {
    // MARK: Deletion

    /// Lets go of a hike that was deleted, whose files have gone from the App
    /// Group. What is still on its way for it is late from here, or it would
    /// file the trail again. A write already under way lands all the same, so
    /// the files are cleared once more behind it.
    func letGo(ofDeletedHike hikeID: UUID) {
        if trackedHikeID == hikeID {
            endFollowActivity(hikeID: nil)
            track(nil)
            // A comparison of its line under way would select it again.
            followedLine = nil
        }
        fixWrites.append { [snapshotWriter, basemaps] in
            let hadTrail = await snapshotWriter.clearTrail(of: hikeID)
            // After the trail, without which none is drawn.
            await basemaps.discard(hikeID)
            if hadTrail { await snapshotWriter.reloadWidget() }
        }
    }
}

extension BackgroundTrailTracker {
    // MARK: Widget basemaps

    /// Renders the stored trail's basemaps again if they no longer frame it.
    /// Called on every return to the foreground as well as on selection,
    /// because rendering needs the network and a trail can be selected offline.
    func refreshBasemaps() {
        Task { [weak self] in
            guard let writer = self?.snapshotWriter else { return }
            guard let snapshot = await writer.load(), let self else { return }
            refreshBasemaps(for: snapshot)
        }
    }

    private func refreshBasemaps(for snapshot: SharedTrailSnapshot) {
        // Framed from the polyline the widget draws, so that the two agree.
        Task { [basemaps] in
            await basemaps.refreshIfNeeded(
                hikeID: snapshot.hikeID,
                polyline: snapshot.polyline
            )
        }
    }
}

extension BackgroundTrailTracker {
    // MARK: Proximity

    /// Everything but ``TrailRegionState/outside`` counts as near: see
    /// ``TrailRegionState/unknown``.
    private var isNearTrackedTrail: Bool {
        // A walk is on its trail, and may be pinned to a hike the registered
        // region is not for.
        if walkedHikeID != nil { return true }
        return regionState != .outside
    }

    /// Starts listening for crossings, then asks for the answer an earlier
    /// process's registration has accrued. Queued and not awaited, because
    /// opening a `CLMonitor` suspends and a launch may have a fix to deal with.
    private func startWatchingTrailRegion() {
        regionWork.append { [weak self] in
            // Checked inside the queued work: a launch asks for this twice, and
            // the first has to have set the flag before the second looks.
            guard let self, !isWatchingTrailRegion else { return }
            isWatchingTrailRegion = true
            await regionMonitor.startObserving { [weak self] state in
                self?.regionStateChanged(to: state)
            }
            regionStateChanged(to: await regionMonitor.currentState())
        }
    }

    /// Waits for the launch to have asked where the phone is. For the suites.
    func waitForTrailRegionWatch() async {
        await regionWork.settle()
    }

    private func regionStateChanged(to state: TrailRegionState) {
        guard regionState != state else { return }
        regionState = state
        syncMonitoring()
    }
}

extension BackgroundTrailTracker {
    // MARK: Shared write path

    /// Updates the live-fix part of the stored snapshot, off the main actor and
    /// in the order the fixes arrived: see ``queueFixWrite(_:)``.
    private func updateStoredLiveFix(
        _ fix: SharedTrailSnapshot.LiveFix?,
        input: HikeRouteInput,
        elevation: SnapshotElevation,
        walk: SharedTrailSnapshot.Walk?
    ) {
        queueFixWrite { tracker, revision in
            guard let write = await tracker.snapshotWriter.applyLiveFix(
                fix,
                input: input,
                elevation: elevation,
                walk: walk,
                ifCurrent: revision,
                rebuilding: tracker.followedLine?.isOwed == true || tracker.lines.owesLine
            ),
                tracker.selectionGeneration.matches(revision)
            else { return }
            await tracker.snapshotWriter.reloadWidget()
            guard tracker.selectionGeneration.matches(revision) else { return }
            tracker.publishFollowActivity(write.snapshot)
            // A moved position needs no new basemap.
            if write.isNewTrail { tracker.refreshBasemaps(for: write.snapshot) }
        }
    }

    /// Replaces the walk part of the stored snapshot and hands what landed to
    /// `completion`. Queued with the fixes, so that a Paused between two of
    /// them is not overwritten by the earlier one.
    ///
    /// - Parameter completion: handed `nil` for a write the store skipped.
    ///   Called either way, because the end of a walk has work to do whether or
    ///   not the write landed.
    func updateStoredWalk(
        _ walk: SharedTrailSnapshot.Walk?,
        hikeID: UUID,
        then completion: @escaping @MainActor (SharedTrailSnapshot?) -> Void = { _ in /* no-op default */ }
    ) {
        queueFixWrite { tracker, revision in
            let written = await tracker.snapshotWriter.applyWalk(walk, hikeID: hikeID, ifCurrent: revision)
            if written != nil { await tracker.snapshotWriter.reloadWidget() }
            completion(written)
        }
    }

    /// Queues one App Group write behind those already on their way, which the
    /// writer's actor alone would not keep in order.
    ///
    /// It also waits for a selection being published, which writes the whole
    /// trail and would drop a fix written before it. `publish` is given the
    /// revision as of this call, so that it can tell when another trail has
    /// since been tracked.
    private func queueFixWrite(
        _ publish: @escaping @MainActor @Sendable (BackgroundTrailTracker, UInt64) async -> Void
    ) {
        let revision = selectionGeneration.current
        let pendingSelection = selectionPublishTask
        fixWrites.append { [weak self] in
            await pendingSelection?.value
            guard let self else { return }
            await publish(self, revision)
        }
    }

    /// Waits for what the live-fix feed has in flight, the matches first
    /// because matching queues the write. For the suites.
    func waitForLiveFixPublish() async {
        await backgroundMatches.settle()
        await fixWrites.settle()
    }
}

extension BackgroundTrailTracker: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        onMainActor { [weak self] in self?.handleBackgroundFix(location) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // The injected monitor is asked, not the one handed in, so that a suite
        // can decide the answer.
        onMainActor { [weak self] in self?.authorizationChanged() }
    }

    /// The grant arrives long after it was asked for, and can be taken away in
    /// Settings. The region follows it, because `CLMonitor` needs Always
    /// access.
    private func authorizationChanged() {
        syncMonitoring()
        syncTrailRegion()
    }
}

// MARK: - The arming decision, and who is allowed to be armed

extension BackgroundTrailTracker {
    // MARK: The settings toggle

    /// Turns background tracking on or off. Discardable because off always
    /// settles: the switch in Settings has to read what on came to.
    @discardableResult func setEnabled(_ enabled: Bool) -> BackgroundTrackingOutcome {
        guard enabled else {
            monitor.stopSignificantLocationUpdates()
            // A registered condition outlives the process, and would go on
            // relaunching the app for a feature that is off.
            clearTrailRegion()
            return .settled
        }
        if monitor.isAlwaysAuthorized {
            syncMonitoring(trackingEnabled: true)
            // The region itself is registered by the next selection or launch.
            // Until then the gate reads unknown.
            defaults.set(false, forKey: SettingsKey.trailRegionCleared)
            startWatchingTrailRegion()
            return .settled
        }
        // Denied or restricted: there is nothing to ask and nothing to start.
        guard monitor.canRequestAlwaysAccess else { return .needsSettings }
        // Asked for even with no hike selected, because the switch is a
        // standing preference. The answer arrives at `authorizationChanged()`.
        monitor.requestAlwaysAccess()
        return .awaitingPrompt
    }

    /// Arms monitoring only while a fix could be used. Otherwise a long drive
    /// would relaunch the app every few hundred metres for nothing, and iOS
    /// reminds the hiker of background location use.
    ///
    /// Every arming site goes through here. Both calls are idempotent.
    ///
    /// - Parameter trackingEnabled: the settings switch. `setEnabled` passes
    ///   its own argument, because the binding behind the switch may not have
    ///   written the new value yet.
    private func syncMonitoring(trackingEnabled: Bool) {
        if trackingEnabled, monitor.isAlwaysAuthorized, trackedHikeID != nil, isNearTrackedTrail {
            monitor.startSignificantLocationUpdates()
        } else {
            monitor.stopSignificantLocationUpdates()
        }
    }

    private func syncMonitoring() {
        syncMonitoring(trackingEnabled: isTrackingEnabled)
    }

    private var isTrackingEnabled: Bool {
        defaults.isOn(.backgroundTracking)
    }

    /// Whether a region is worth registering: with the switch off nothing reads
    /// the answer, and without Always access `CLMonitor` gives none.
    private var wantsTrailRegion: Bool {
        isTrackingEnabled && monitor.isAlwaysAuthorized
    }

    /// Brings the registered region in line with the settings switch, the grant
    /// and whether a trail is tracked. A launch may have one to remove, because
    /// a condition outlives the process that added it.
    func syncTrailRegion() {
        guard wantsTrailRegion else {
            clearTrailRegion()
            return
        }
        // Watched all the same, for the region a selection will register.
        if trackedHikeID == nil { clearTrailRegion() }
        startWatchingTrailRegion()
    }

    /// Removes the registered condition, once: opening a monitor costs a
    /// `CLLocationManager` and an XPC connection, so a launch with the feature
    /// off remembers that nothing is left to remove.
    func clearTrailRegion() {
        regionState = .unknown
        let revision = selectionGeneration.current
        regionWork.append { [weak self] in
            guard let self else { return }
            // A trail selected since registers a region of its own, which this
            // would take down.
            guard selectionGeneration.matches(revision) || !wantsTrailRegion else { return }
            // Asked here and not at the call site: a launch queues this twice,
            // and the first writes the flag only as it ends.
            guard !defaults.bool(forKey: SettingsKey.trailRegionCleared) else { return }
            await regionMonitor.setRegion(nil)
            defaults.set(true, forKey: SettingsKey.trailRegionCleared)
        }
    }
}
