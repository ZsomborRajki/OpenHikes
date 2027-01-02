//
//  OpenHikesModel.swift
//  OpenHikes
//
//  App-wide dependencies, and the few decisions made between them rather than
//  inside any one of them. How a launch assembles one is
//  `OpenHikesModel+Composition.swift`, and what it cleans up
//  `OpenHikesModel+LaunchSweeps.swift`.
//
//  What two screens share is kept here, because the map and the sheet do not
//  own each other and a `@State` in either is rebuilt by the other's
//  navigation.
//

import Foundation
import Observation
import OpenHikesData
import SwiftData

nonisolated struct StorageStartupIssue: Equatable, Sendable {
    let underlyingDescription: String
}

@Observable
final class OpenHikesModel {
    let container: ModelContainer
    let backgroundTracker: BackgroundTrailTracker
    let autoSaveController: AutoSaveController
    let hikeRecorder: HikeRecorder
    /// The walk under way along a followed trail, if any. It outlives the
    /// screen that starts it. See ``TrailWalkSession``.
    let walkSession: TrailWalkSession
    /// What says which way to go before each junction of the walk under
    /// way, while the hiker has it on — see ``JunctionGuide``.
    let junctionGuide: JunctionGuide
    let locationManager: LocationManager
    /// What asks the view tree to open a hike from outside it. The root view
    /// reads this instance alone.
    let hikeOpenRequests = HikeOpenRequests()
    let weatherManager: WeatherManager
    /// What the weather badge is about. `WeatherSubject.swift` says what sets
    /// it.
    let weatherFocus: WeatherFocus
    /// The OSM trail graph, shared with ``hikeRecorder``: it owns a durable
    /// cache and an in-flight request table, which a second instance would
    /// double. The trail maker has the one other provider. See
    /// ``TrailGraphProviders``.
    let trailGraphProvider: (any TrailGraphProviding)?
    // periphery:ignore - held and never read: releasing it ends the
    // observation.
    @ObservationIgnored private let trailGraphRelease: LifecycleObservation
    /// Reports on the CloudKit mirroring SwiftData does for the store built
    /// above, and remembers whether the user wants it at all. It carries
    /// nothing about this device: see ``HikeLocalState``.
    let cloudSync: CloudSyncCoordinator
    /// Whether this Apple Account has OpenHikes Pro. Its StoreKit listener has
    /// to outlive any screen.
    let proSubscription: ProSubscriptionStore
    /// The icon the app wears on the Home Screen — see ``AppIconController``.
    let appIcons: AppIconController
    /// The published hikes the sheet is showing, and the thresholds that
    /// decide when to ask for more. See ``CommunityBrowser``.
    let community: CommunityBrowser
    /// The trail being drawn, whether the map is offering to draw one, and
    /// where a half-drawn one is kept. See ``TrailDraftController``.
    let trailMaker: TrailDraftController
    /// The record button under the maker's on the map. See ``RecordingEntry``.
    let recordingEntry: RecordingEntry
    /// Every hike in the library, as the map draws it faded beneath the
    /// selected one, read off the main actor by the task the map's view
    /// starts; a tap on one opens through ``hikeOpenRequests``. See
    /// ``LibraryLines``.
    let libraryLines: LibraryLines
    /// What a Stop, an End or a finished trail came to, for the view that owns
    /// the sheet's path — see ``ActivityEnding``.
    let activityEndings = EventFeed<ActivityEnding>()
    /// The ids of hikes the store was found without while the map or a screen
    /// still held them, for the view that owns both — see
    /// ``letGo(ofDeletedHike:selectedHike:sheet:highlight:)``.
    let hikesFoundGone = EventFeed<UUID>()
    /// The question both of a recording's Stops ask — the bar's and the
    /// capsule's. See ``RecordingStopQuestion``.
    let recordingStop: RecordingStopQuestion
    /// The question both of a walk's Ends ask. See ``WalkEndQuestion``.
    let walkEnd: WalkEndQuestion
    /// The App Store's rating prompt, asked for after a named recording and a
    /// finished trail, or `nil` for a launch under test. See
    /// ``AppReviewPrompt``.
    let reviewPrompt: AppReviewPrompt?
    /// The recording's or the walk's controls on the map, wherever their own
    /// screen is not in front. See ``MapActivityCapsule``.
    let activityCapsule: MapActivityCapsule
    /// The first-run tips, or `nil` for a launch that shows none. Loaded by
    /// ``startTips()`` rather than in `init`, which runs for every model a
    /// suite builds.
    @ObservationIgnored private(set) var tips: AppTips?

    /// The open hike's marked places, observed directly by the map. It keeps
    /// the hiker's show-places switch in this model's defaults. See
    /// ``TrailPlacePinController``.
    let placePins: TrailPlacePinController
    /// The trim *Edit Route* has under way, observed directly by the map. See
    /// ``RouteTrimPreview``.
    let routeTrim = RouteTrimPreview()
    /// The selected hike's line colours, observed directly by the map. See
    /// ``RouteShading``.
    let routeShading: RouteShading
    /// Where the selected hike's line is read, once and off the main actor,
    /// for every reader of it. See ``SelectedLine``.
    let selectedLine: SelectedLine
    /// Has those readers look again when another context saves the selected
    /// hike, such as an edit mirrored in from another device, and says when one
    /// deleted it, which nothing in this context is told of reliably.
    let selectedLineStoreWatch: SelectedLineStoreWatch
    /// What the place cards ask Wikipedia through, and what it has answered
    /// this launch, or `nil` for a launch that must not ask. See
    /// ``makeWikidataLookup()``.
    let wikidataLookup: WikidataPlaceLookup? = OpenHikesModel.makeWikidataLookup()
    /// The countries downloaded for the OpenHikes map, and those to download.
    /// A suite's has no server and lists nothing. See
    /// ``OfflineCountries/forThisLaunch()``.
    let offlineCountries = OfflineCountries.forThisLaunch()

    /// Where the app asks OpenStreetMap what is on a trail, or `nil` for a
    /// launch that must not ask. One source for every search, so that they
    /// share one ``OverpassConversation`` and its rate-limit gate. The maker
    /// is built first and holds it.
    var placeSource: (any TrailPointSourcing)? { trailMaker.finder.source }

    /// Autocomplete for the map sheet's search field. The map reports a
    /// settled region to it, and the sheet drives the query. See
    /// ``SearchCompleter/regionDidSettle(_:)``.
    let searchCompleter = SearchCompleter()
    /// Submissions waiting for a person, which is an empty list for everybody
    /// who is not a reviewer. See ``CommunityReviewQueue``.
    let communityReview: CommunityReviewQueue
    /// The people this device has blocked. Built off ``defaults``, so a
    /// UI-testing launch blocks in its own scratch domain.
    let communityBlocks: CommunityBlockList
    /// How a hike is shared and how a shared one is opened, or `nil` for a
    /// launch that must not reach CloudKit. See
    /// ``makeCommunityTransport(retryDeadline:)``.
    let communityTransport: CommunityTransport?
    /// Where *Share Link* makes and stops a hike's links, one queue for every
    /// screen, or `nil` for a launch that must not reach the public database
    /// — see ``makeHikeLinkPublisher()``.
    let hikeLinks: HikeLinkSharing? = OpenHikesModel.makeHikeLinkPublisher().map { HikeLinkSharing(publisher: $0) }
    /// Where the hiking-routes layer's squares come from, or `nil` for a
    /// launch that must not reach the tile server — see
    /// ``HikingRouteSquares/forThisLaunch()``.
    let hikingRouteSquares: HikingRouteSquares?
    /// The link to a paired Apple Watch, or `nil` for a launch that must not
    /// open one. There is exactly one, because `WCSession.default` has a
    /// single delegate slot: a second coordinator would silently take every
    /// delivery from the first.
    let watchLink: WatchSessionCoordinator?
    /// What the buttons on a reminder do, held because
    /// `UNUserNotificationCenter.delegate` is a weak reference. Built only
    /// when there are reminders to act on.
    @ObservationIgnored private var reminderActions: MovementReminderActions?
    /// `false` for the whole run once the store could not be opened: the
    /// in-memory one in its place reads without an error and holds none of the
    /// saved hikes, so what it lacks is not gone.
    let storageIsDurable: Bool
    /// What the *Saved Hikes Unavailable* alert presents, and `nil` again once
    /// it is dismissed. Ask ``storageIsDurable`` what the store is.
    var startupIssue: StorageStartupIssue?

    let defaults: UserDefaults
    /// The settings the always-on screens read. See ``StoredSettings`` for why
    /// not `@AppStorage`.
    let storedSettings: StoredSettings

    /// Tells the `.inactive` step of leaving the foreground from the one on
    /// the way back. Not a `@State` on the scene, which would invalidate the
    /// scene at every phase, and not `private`, because its handlers are in
    /// `OpenHikesModel+SceneLifecycle.swift`.
    @ObservationIgnored var lifecycleGate = SceneLifecycleGate()
    /// Set by ``runLaunchSweeps(in:files:)`` alone.
    @ObservationIgnored var hasRunLaunchSweeps = false

    init(
        container: ModelContainer,
        backgroundTracker: BackgroundTrailTracker,
        autoSaveController: AutoSaveController,
        hikeRecorder: HikeRecorder,
        locationManager: LocationManager,
        weatherManager: WeatherManager,
        trailGraphProvider: (any TrailGraphProviding)? = nil,
        routingGraphProvider: (any TrailGraphProviding)? = nil,
        overpassDeadline: OverpassRetryDeadline = OverpassRetryDeadline(),
        movementReminders: MovementReminderController? = nil,
        walkSession: TrailWalkSession? = nil,
        communityTransport: CommunityTransport? = nil,
        hikingRouteSquares: HikingRouteSquares? = nil,
        selectedLine: SelectedLine = SelectedLine(),
        defaults: UserDefaults = .standard,
        lifecycleCenter: NotificationCenter = .default,
        startupIssue: StorageStartupIssue? = nil,
        isSyncingThisLaunch: Bool = false
    ) {
        self.container = container
        storageIsDurable = startupIssue == nil
        self.backgroundTracker = backgroundTracker
        self.autoSaveController = autoSaveController
        self.hikeRecorder = hikeRecorder
        let session = walkSession
            ?? Self.makeWalkSession(container, backgroundTracker, movementReminders, hikeRecorder, weatherManager)
        self.walkSession = session
        junctionGuide = JunctionGuide.forThisLaunch(walk: session, graph: trailGraphProvider, defaults: defaults)
        // The hiker standing at the end of a recording is not walking it
        // again.
        hikeRecorder.recordingDidSave = { [weak session] in session?.recordingDidSave(hikeID: $0) }
        // The retry of a *Record Instead* whose start failed must not reach
        // over a walk started since. See ``HikeRecorder/unclaimedSeed``.
        session.walkDidStart = { [weak hikeRecorder] in hikeRecorder?.letGoOfUnclaimedWalk() }
        recordingEntry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: hikeOpenRequests)
        libraryLines = LibraryLines(openRequests: hikeOpenRequests)
        reviewPrompt = AppReviewPrompt.forThisLaunch()
        recordingStop = RecordingStopQuestion(recorder: hikeRecorder, endings: activityEndings, review: reviewPrompt)
        walkEnd = Self.makeWalkEnd(walks: session, endings: activityEndings, review: reviewPrompt)
        activityCapsule = MapActivityCapsule(
            recorder: hikeRecorder,
            walk: session,
            recordingStop: recordingStop,
            walkEnd: walkEnd,
            openRequests: hikeOpenRequests
        )
        self.communityTransport = communityTransport
        self.hikingRouteSquares = hikingRouteSquares
        proSubscription = Self.makeProSubscription()
        appIcons = Self.makeAppIcons(subscription: proSubscription)
        // The maker's own provider, where a launch has two: see
        // ``TrailGraphProviders``.
        let makerGraph = routingGraphProvider ?? trailGraphProvider
        trailMaker = Self.makeTrailMaker(container, makerGraph, overpassDeadline, defaults)
        placePins = Self.makePlacePins(defaults: defaults, maker: trailMaker)
        self.selectedLine = selectedLine
        selectedLineStoreWatch = SelectedLineStoreWatch(
            hikeIsGone: Self.clearingWidgets(thenTelling: hikesFoundGone), lineMayHaveChanged: selectedLine.refresh
        )
        routeShading = RouteShading(provider: trailGraphProvider, defaults: defaults, lines: selectedLine)
        watchLink = Self.makeWatchLink(
            container: container, recorder: hikeRecorder, defaults: defaults, storageIsDurable: storageIsDurable
        )
        communityBlocks = CommunityBlockList(defaults: defaults)
        community = Self.makeCommunityBrowser(transport: communityTransport, blocks: communityBlocks, maker: trailMaker)
        communityReview = CommunityReviewQueue(transport: communityTransport?.publishing)
        self.locationManager = locationManager
        // The map can move a walk on while the hiker reads another screen,
        // even with junction warnings and Background Trail Tracking both off.
        locationManager.didMove = { [weak backgroundTracker] in backgroundTracker?.hikerMoved(to: $0) }
        self.weatherManager = weatherManager
        // Whatever a manager handed in is already showing. A launch's own
        // shows nothing yet, and its stored reading goes on the badge after
        // the first frame: see *A launch* in `OpenHikesModel+Weather.swift`.
        weatherFocus = WeatherFocus(subject: weatherManager.state.subject)
        self.trailGraphProvider = trailGraphProvider
        trailGraphRelease = Self.releaseOnMemoryWarning([trailGraphProvider, routingGraphProvider], on: lifecycleCenter)
        self.defaults = defaults
        storedSettings = StoredSettings(defaults: defaults)
        self.startupIssue = startupIssue
        // A store that failed to open leaves the in-memory fallback, which
        // mirrors nothing whatever the switch says.
        cloudSync = CloudSyncCoordinator(
            defaults: defaults, isSyncingThisLaunch: isSyncingThisLaunch, storageIsDurable: storageIsDurable
        )
        // Before the launch work, which opens the downloads while it adopts
        // the walk under way.
        passOnDownloads()
        letRecoveryWaitForDownloads()
        startLaunchWork()
        // Last, because it needs the recorder and the session. A launch
        // without a controller registers no delegate.
        if let movementReminders {
            wire(movementReminders)
        }
    }

    /// What a launch sets going once every dependency is built. Each start
    /// keeps the guard that keeps it from a suite or from a store that failed
    /// to open.
    private func startLaunchWork() {
        cloudSync.start()
        // Not in the root view's launch task: a launch the system makes only
        // to finish a country's download shows no view.
        Task { [offlineCountries] in await offlineCountries.start() }
        // Nor is this, because a background relaunch shows no view either. See
        // ``TrailWalkSession/restoreAtLaunch(now:passingOver:)``.
        if !AppLaunchEnvironment.isRunningTests, storageIsDurable {
            walkSession.restoreAtLaunch()
        }
    }

    /// Has a walk, and a leg of the maker's, that read its trail graph before
    /// the downloads opened read it again once they have.
    private func passOnDownloads() {
        offlineCountries.downloadsDidOpen = { [weak junctionGuide, weak trailMaker] in
            junctionGuide?.downloadsDidChange()
            trailMaker?.downloadsDidChange()
        }
    }

    /// Has a Stop the recorder's recovery saves, which reads its trail graph
    /// once, wait a while for the downloads to open: see
    /// ``HikeRecorder/downloadsOpened``.
    private func letRecoveryWaitForDownloads() {
        hikeRecorder.downloadsOpened = { [offlineCountries] in
            await offlineCountries.launchOpening(within: HikeRecorder.downloadsOpeningBudget)
        }
    }

    private func wire(_ movementReminders: MovementReminderController) {
        movementReminders.hasActiveRecording = { [weak hikeRecorder] in
            hikeRecorder?.isActive ?? false
        }
        // Not the `HikeIntentCoordinator` that `OpenHikesApp` registers:
        // asking `AppDependencyManager` for one that a test launch never
        // registered traps. The coordinator holds no state, so the two cannot
        // disagree.
        reminderActions = MovementReminderActions(
            recording: HikeIntentCoordinator(
                recorder: hikeRecorder,
                container: container,
                walkUnderWay: { [weak walkSession] in walkSession?.walkBesideNewRecording() }
            ),
            walkSession: walkSession
        ).registerAsNotificationDelegate()
    }

    func selectedHikeDidChange(to hike: Hike?) {
        let finishedHike = browsableHike(hike)
        autoSaveController.hikeSelectionChanged(to: finishedHike)
        routeShading.follow(finishedHike)
        if !AppLaunchEnvironment.isRunningTests {
            backgroundTracker.hikeSelectionChanged(to: finishedHike)
        }
        // After the readers, whose asking started the read it watches from.
        if let finishedHike {
            selectedLineStoreWatch.follow(finishedHike, since: selectedLine.readBegan(for: finishedHike) ?? .now)
        } else {
            selectedLineStoreWatch.stopFollowing()
        }
        defaults.set(
            finishedHike?.id.uuidString,
            forKey: SettingsKey.lastSelectedHikeID
        )
    }

    /// Re-evaluates tile auto-save after the map source changed, and only
    /// that: republishing the widget would spend a reload on a settings tap.
    /// It is no selection either, so a hike whose saved map was deleted stays
    /// held down.
    func tileProviderDidChange(selectedHike hike: Hike?) {
        autoSaveController.reannounceSelection(browsableHike(hike))
    }

    /// An active recording is selected in the list, but it is not a finished
    /// route to browse, auto-save for, or match background fixes against. The
    /// recorder owns its live trace and widget state.
    private func browsableHike(_ hike: Hike?) -> Hike? {
        let currentRecordingHikeID = hikeRecorder.currentHike?.id
        return hike.flatMap { selectedHike in
            selectedHike.belongsToActiveRecording(
                currentHikeID: currentRecordingHikeID
            ) ? nil : selectedHike
        }
    }

    func restoreLastSelectedHike(in modelContext: ModelContext) -> Hike? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return lastSelectedHike { id in try TrailWalkSession.fetchHike(in: modelContext, id: id) }
    }

    /// The hike the last launch left selected. One deleted on another device
    /// since is let go of here, or ``backgroundTracker``, which begins every
    /// launch on the stored id, would go on tracking it. A fetch that fails, or
    /// that asks the in-memory fallback, says nothing of the row.
    func lastSelectedHike(fetching fetch: (UUID) throws -> Hike?) -> Hike? {
        guard let stored = defaults.string(forKey: SettingsKey.lastSelectedHikeID),
              let id = UUID(uuidString: stored) else { return nil }
        do {
            if let hike = try fetch(id) { return hike }
        } catch {
            return nil
        }
        if storageIsDurable { selectedHikeDidChange(to: nil) }
        return nil
    }
}

// In this file because ``tips`` is set nowhere else.
extension OpenHikesModel {
    /// Loads the first-run tips for this launch, once and before any view
    /// exists, because TipKit has to be configured before a tip is drawn. A
    /// launch whose store failed to open gets none. See ``TipLaunch``.
    func startTips() {
        guard tips == nil else { return }
        tips = AppTips.forThisLaunch(storageIsDurable: storageIsDurable)
    }
}
