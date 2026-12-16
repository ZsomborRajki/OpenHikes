//
//  OpenHikesModel.swift
//  OpenHikes
//
//  App-wide dependencies and coordination shared by the scene and root view.
//
//  What this file holds is the list: what the app depends on, and the handful
//  of decisions that have to be made *between* those dependencies rather than
//  inside any one of them. Everything that is a subject of its own sits beside
//  it, so this list stays readable as one:
//
//  - `OpenHikesModel+Composition.swift` — how a launch assembles one, and which
//    store it opens.
//  - `OpenHikesModel+AutoPause.swift` — where a debug build keeps Auto-Pause's
//    evidence, and how long a stop takes under UI automation.
//  - `OpenHikesModel+TrailSources.swift` — the trail graphs and the place
//    search a launch reads.
//  - `OpenHikesModel+TrailPhotos.swift` — the trail maker's and the community
//    map's photo source, and the maker's copy into a saved hike.
//  - `OpenHikesModel+Wikidata.swift` — where the place cards ask Wikipedia.
//  - `OpenHikesModel+SceneLifecycle.swift` — leaving the foreground and coming
//    back.
//  - `OpenHikesModel+Weather.swift` — the polling loop.
//  - `OpenHikesModel+LaunchSweeps.swift` — what a launch cleans up: deleting
//    the tiles, photos and device-local rows nothing claims, removing retired
//    device reports, and reopening or closing the walk left in progress.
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
    /// The walk under way along a followed trail, if any. Owned here rather
    /// than by the detail view because it outlives the screen that starts it
    /// — see ``TrailWalkSession``.
    let walkSession: TrailWalkSession
    /// What says which way to go before each junction of the walk under
    /// way, while the hiker has it on — see ``JunctionGuide``.
    let junctionGuide: JunctionGuide
    let locationManager: LocationManager
    /// Where ``OpenHikeIntent`` leaves a request for the view tree to pick up.
    ///
    /// Owned here rather than by ``OpenHikesView`` because the intent needs it
    /// registered with `AppDependencyManager` at launch, and a `@State` on a
    /// view does not exist until the view does — the system can launch this
    /// process *to run an intent*.
    let hikeOpenRequests = HikeOpenRequests()
    let weatherManager: WeatherManager
    /// What the weather badge is about. Written by the three places that can
    /// say — the recorder, hike selection and search — and read by nothing
    /// else; see ``WeatherSubject``.
    let weatherFocus: WeatherFocus
    /// Movement, coarsely, for the things that care about a region rather than
    /// a position. Only the weather poll uses it today. Armed and disarmed
    /// with the foreground — see ``sceneDidBecomeActive()``.
    let significantLocations: SignificantLocationFeed
    /// The OSM trail graph, shared with ``hikeRecorder`` rather than built
    /// per consumer: it owns a durable cache and an in-flight request table,
    /// and a second instance would keep its own copy of both and double the
    /// requests. The trail maker has the one other provider, for the roads
    /// the squares leave out, and the two share the retry deadline Overpass
    /// hands back when it rate-limits us — see
    /// ``makeTrailGraphProviders(retryDeadline:)``.
    let trailGraphProvider: (any TrailGraphProviding)?
    /// Reports on the CloudKit mirroring SwiftData does for the store built
    /// above, and remembers whether the user wants it at all.
    ///
    /// Deliberately does *not* carry tiles or anything else describing this
    /// device's disk: see ``HikeLocalState``, which lives in the second,
    /// unmirrored store for exactly that reason.
    let cloudSync: CloudSyncCoordinator
    /// Whether the two commercial map sources are unlocked, and the paywall's
    /// backing store. Built here rather than per-view because the answer has to
    /// outlive Settings: ``MapEntitlement`` is read on every provider
    /// resolution, including from off-main auto-save.
    let entitlement: MapEntitlementStore
    /// The published hikes the sheet is showing, and the thresholds that
    /// decide when to ask for more — see ``CommunityBrowser``.
    ///
    /// Owned here rather than by the sheet because two screens feed it and
    /// neither owns the other: the map reports a settled region to it, and the
    /// sheet draws its results. A `@State` in either would be rebuilt by the
    /// other's navigation.
    let community: CommunityBrowser
    /// The trail being drawn, whether the map is offering to draw one, and
    /// where a half-drawn one is kept.
    ///
    /// Owned here rather than by either screen that touches it, for the reason
    /// ``community`` is: the pill and the canvas are on the map, the maker's
    /// own screen is inside the sheet, and neither owns the other. A `@State`
    /// in either would be rebuilt by the other's navigation — and the draft
    /// has to survive being navigated away from, which is the whole point of
    /// writing it down. See ``TrailDraftController``.
    let trailMaker: TrailDraftController
    /// The record button under the maker's on the map. See ``RecordingEntry``.
    let recordingEntry: RecordingEntry
    /// Every hike in the library, as the map draws it faded beneath the
    /// selected one, read off the main actor by the task the map's view
    /// starts; a tap on one opens through ``hikeOpenRequests``. See
    /// ``LibraryLines``.
    let libraryLines: LibraryLines
    /// What a Stop or an End came to, for the view that owns the sheet's
    /// path — see ``ActivityEnding``.
    let activityEndings = EventFeed<ActivityEnding>()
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
    /// ``startTips()`` rather than in `init`, because TipKit is configured
    /// once a process and `init` runs for every model a suite builds — see
    /// ``AppTips``.
    @ObservationIgnored private(set) var tips: AppTips?

    /// The open hike's marked places, observed directly by the map. Owned
    /// here rather than as a `@State` of the root view because it keeps the
    /// hiker's show-places switch, and a UI-testing launch has to keep that in
    /// its scratch defaults rather than the developer's. See
    /// ``TrailPlacePinController``.
    let placePins: TrailPlacePinController
    /// The trim *Edit Route* has under way, observed directly by the map.
    /// Owned here because the screen that makes one is inside the sheet and
    /// the map that draws it is behind it — see ``RouteTrimPreview``.
    let routeTrim = RouteTrimPreview()
    /// The selected hike's line colours, observed directly by the map.
    /// Owned here for the reasons ``placePins`` is — it keeps a setting the
    /// hiker chose, and it needs ``trailGraphProvider`` — see
    /// ``RouteShading``.
    let routeShading: RouteShading
    /// Where the selected hike's line is read, once and off the main actor,
    /// for the map's projection and colours, auto-save and the widget — see
    /// ``SelectedLine``. Owned here because three of the four are, and the
    /// root view hands it to the fourth.
    let selectedLine: SelectedLine
    /// Has those readers look again when another context saves the selected
    /// hike, such as an edit mirrored in from the hiker's other device, which
    /// nothing in this context is told of reliably (#1228).
    let selectedLineStoreWatch: SelectedLineStoreWatch
    /// What the place cards ask Wikipedia through, and what it has answered
    /// this launch, or `nil` for a launch that must not ask. Made beside its
    /// declaration, as ``offlineCountries`` is, because it needs nothing
    /// `init` is handed. See ``makeWikidataLookup()``.
    let wikidataLookup: WikidataPlaceLookup? = OpenHikesModel.makeWikidataLookup()
    /// The countries downloaded for the OpenHikes map, and those to download
    /// (#1482). A suite's has no server and lists nothing — see
    /// ``OfflineCountries/forThisLaunch()``.
    let offlineCountries = OfflineCountries.forThisLaunch()

    /// Where the app asks OpenStreetMap what is on a trail — the maker's
    /// *Search this area*, a saved hike's *Places Around Trail* and the
    /// recording screen's *Add Place*. One source for all three, so they share
    /// one ``OverpassConversation`` and its rate-limit gate. `nil` for a
    /// launch that must not ask — see ``makeTrailPointSource(squares:retryDeadline:)``. The
    /// maker's, read through its finder, because the maker is built first and
    /// holds it.
    var placeSource: (any TrailPointSourcing)? { trailMaker.finder.source }

    /// Autocomplete for the map sheet's search field.
    ///
    /// Owned here for the same reason ``community`` is, and it is the same two
    /// screens: the map reports a settled region to it so suggestions are
    /// answered near the map, and the sheet drives the query and draws the
    /// results. A `@State` in either would be rebuilt by the other's
    /// navigation — see ``SearchCompleter/regionDidSettle(_:)``.
    let searchCompleter = SearchCompleter()
    /// Submissions waiting for a person, which is an empty list for everybody
    /// who is not a reviewer.
    ///
    /// Owned here beside ``community`` and for the same reason: the tab
    /// selection that fills it lives in the sheet and the screen that empties
    /// it is pushed from the map, so neither owns the other. Separate from
    /// ``CommunityBrowser`` because it answers a different question of a
    /// different record type with a different permission — see
    /// ``CommunityReviewQueue``.
    let communityReview: CommunityReviewQueue
    /// The people this device has blocked, which both the browse lists and the
    /// Settings section read.
    ///
    /// Owned here rather than by either, for the same reason ``community`` is:
    /// ``CommunityBrowser`` filters through it and ``BlockedHikersSettings``
    /// undoes entries in it, and neither of those screens owns the other. Built off
    /// ``defaults`` so a UI-testing launch blocks into its own scratch domain
    /// rather than the hiker's.
    let communityBlocks: CommunityBlockList
    /// How a hike is shared and how a shared one is opened, or `nil` for a
    /// launch that must not reach CloudKit — see
    /// ``makeCommunityTransport(retryDeadline:)``. Held so the share sheet and the preview
    /// screen use the same one the browser does.
    let communityTransport: (any CommunityTransporting)?
    /// Where *Share Link* makes and stops a hike's links, one queue for every
    /// screen, or `nil` for a launch that must not reach the public database
    /// — see ``makeHikeLinkPublisher()``.
    let hikeLinks: HikeLinkSharing? = OpenHikesModel.makeHikeLinkPublisher().map { HikeLinkSharing(publisher: $0) }
    /// Where the hiking-routes layer's squares come from, or `nil` for a
    /// launch that must not reach CloudKit — a suite's, a UI test's or a
    /// preview's; see ``HikingRouteSquares/forThisLaunch()``.
    let hikingRouteSquares: HikingRouteSquares?
    /// The link to a paired Apple Watch, or `nil` for a launch that must not
    /// open one — see ``makeWatchLink(container:recorder:defaults:storageIsDurable:)``.
    ///
    /// Held here rather than built where it is used because it is long-lived
    /// and has exactly one instance: `WCSession.default` is a singleton, its
    /// delegate is a single slot, and a second coordinator assigned to it
    /// would silently take every delivery away from the first.
    let watchLink: WatchSessionCoordinator?
    /// What the buttons on a reminder do. Held because
    /// `UNUserNotificationCenter.delegate` is a weak reference and this is the
    /// object it points at; built only when there are reminders to act on.
    @ObservationIgnored private var reminderActions: MovementReminderActions?
    var startupIssue: StorageStartupIssue?

    let defaults: UserDefaults
    /// The settings the always-on screens read, published only when they
    /// change — see ``StoredSettings`` for why not `@AppStorage`.
    let storedSettings: StoredSettings

    /// Distinguishes the `.inactive` step of leaving the foreground from the
    /// one on the way back, which are otherwise identical.
    ///
    /// Held here rather than as `@State` on the scene: `@State` invalidates
    /// its declaring view whether or not `body` reads it, and this one is read
    /// by nothing that draws. In the class body rather than beside the handlers
    /// in `OpenHikesModel+SceneLifecycle.swift` because a stored property
    /// cannot live in an extension, which is also why it is not `private`.
    @ObservationIgnored var lifecycleGate = SceneLifecycleGate()

    init(
        container: ModelContainer,
        backgroundTracker: BackgroundTrailTracker,
        autoSaveController: AutoSaveController,
        hikeRecorder: HikeRecorder,
        locationManager: LocationManager,
        weatherManager: WeatherManager,
        significantLocations: SignificantLocationFeed,
        trailGraphProvider: (any TrailGraphProviding)? = nil,
        routingGraphProvider: (any TrailGraphProviding)? = nil,
        overpassDeadline: OverpassRetryDeadline = OverpassRetryDeadline(),
        movementReminders: MovementReminderController? = nil,
        walkSession: TrailWalkSession? = nil,
        communityTransport: (any CommunityTransporting)? = nil,
        hikingRouteSquares: HikingRouteSquares? = nil,
        selectedLine: SelectedLine = SelectedLine(),
        defaults: UserDefaults = .standard,
        startupIssue: StorageStartupIssue? = nil,
        isSyncingThisLaunch: Bool = false
    ) {
        self.container = container
        self.backgroundTracker = backgroundTracker
        self.autoSaveController = autoSaveController
        self.hikeRecorder = hikeRecorder
        // The recorder stays the single authority on which hike is a draft;
        // the session only asks.
        let session = walkSession
            ?? Self.makeWalkSession(container, backgroundTracker, movementReminders, hikeRecorder, weatherManager)
        self.walkSession = session
        junctionGuide = JunctionGuide.forThisLaunch(walk: session, graph: trailGraphProvider, defaults: defaults)
        // And the recorder says when a draft stops being one, so the hiker
        // standing at the end of a recording is not walking it again.
        hikeRecorder.recordingDidSave = { [weak session] in session?.recordingDidSave(hikeID: $0) }
        // And the session says when a walk starts, which the retry of a
        // *Record Instead* whose start failed must not reach over — see
        // ``HikeRecorder/unclaimedSeed``.
        session.walkDidStart = { [weak hikeRecorder] in hikeRecorder?.letGoOfUnclaimedWalk() }
        // The map's controls for a recording and a walk, and the questions
        // their Stop and End ask.
        recordingEntry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: hikeOpenRequests)
        libraryLines = LibraryLines(openRequests: hikeOpenRequests)
        reviewPrompt = Self.makeReviewPrompt(walks: session)
        recordingStop = RecordingStopQuestion(recorder: hikeRecorder, endings: activityEndings, review: reviewPrompt)
        walkEnd = WalkEndQuestion(session: session, endings: activityEndings, review: reviewPrompt)
        activityCapsule = MapActivityCapsule(
            recorder: hikeRecorder,
            walk: session,
            recordingStop: recordingStop,
            walkEnd: walkEnd,
            openRequests: hikeOpenRequests
        )
        self.communityTransport = communityTransport
        self.hikingRouteSquares = hikingRouteSquares
        entitlement = Self.makeEntitlement(defaults: defaults)
        // The maker routes over roads as well as trails, so it reads a graph
        // of its own where a launch has one: see
        // ``makeDependencies(container:defaults:)``.
        trailMaker = Self.makeTrailMaker(
            container: container,
            graph: routingGraphProvider ?? trailGraphProvider,
            overpassDeadline: overpassDeadline,
            defaults: defaults
        )
        placePins = Self.makePlacePins(defaults: defaults, maker: trailMaker)
        self.selectedLine = selectedLine
        selectedLineStoreWatch = SelectedLineStoreWatch { selectedLine.refresh() }
        routeShading = RouteShading(provider: trailGraphProvider, defaults: defaults, lines: selectedLine)
        watchLink = Self.makeWatchLink(
            container: container, recorder: hikeRecorder, defaults: defaults, storageIsDurable: startupIssue == nil
        )
        communityBlocks = CommunityBlockList(defaults: defaults)
        community = Self.makeCommunityBrowser(transport: communityTransport, blocks: communityBlocks, maker: trailMaker)
        // The same transport the browser got, or the same `nil`: a launch that
        // must not reach CloudKit must not reach it for this either, and a
        // queue with no transport simply never asks.
        communityReview = CommunityReviewQueue(transport: communityTransport)
        self.locationManager = locationManager
        self.weatherManager = weatherManager
        self.significantLocations = significantLocations
        // Whatever a manager handed in is already showing. A launch's own is
        // showing nothing yet: the stored reading goes back on the badge
        // after the first frame, with no subject here behind it, and stays
        // until a selection, a search or the hiker's first fix gives the
        // poll one — see *A launch* in `OpenHikesModel+Weather.swift`.
        weatherFocus = WeatherFocus(subject: weatherManager.state.subject)
        self.trailGraphProvider = trailGraphProvider
        self.defaults = defaults
        storedSettings = StoredSettings(defaults: defaults)
        self.startupIssue = startupIssue
        // `storageIsDurable` is the whole of what a failed store means to
        // sync: the fallback container is in-memory, and an in-memory store
        // does not mirror whatever the switch says.
        cloudSync = CloudSyncCoordinator(
            defaults: defaults,
            isSyncingThisLaunch: isSyncingThisLaunch,
            storageIsDurable: startupIssue == nil
        )
        // Before the launch work, which opens the downloads in a task of its
        // own while it adopts the walk under way: a walk that read its graph
        // before they opened reads it again once they have.
        offlineCountries.downloadsDidOpen = { [weak junctionGuide] in junctionGuide?.downloadsDidChange() }
        letRecoveryWaitForDownloads()
        startLaunchWork()
        // Last, because both halves need dependencies built above: the
        // recorder answers the precedence question the walk's reminder asks,
        // and the buttons act on the recorder and the session. Only a launch
        // that has a controller registers a delegate — a suite has neither.
        if let movementReminders {
            wire(movementReminders)
        }
    }

    /// What a launch sets going once every dependency is built: the sync
    /// report, the launch's own deletions and downloads, and the walk a
    /// background relaunch has to adopt. Apart from `init` so that `init`
    /// only builds; each start keeps the guard that keeps it from a suite or
    /// from a store that failed to open.
    private func startLaunchWork() {
        cloudSync.start()
        // Behind the test guard for the same reason every other startup writer
        // is: both unit-test bundles are hosted by the app, and a launch a
        // suite hosts deletes nothing.
        if !AppLaunchEnvironment.isRunningTests {
            Task { await Self.removeRetiredDeviceReports() }
        }
        // Here rather than in the root view's launch task for the walk's
        // reason below: a launch the system makes only to finish a country's
        // download shows no view, and the next one installs what landed.
        // A suite's model has nothing to start.
        Task { [offlineCountries] in await offlineCountries.start() }
        // Behind the same guard, and for the same reason: adopting a walk
        // writes the sidecar and pins the tracker, underneath suites that own
        // their own. Here rather than in the root view's launch task because
        // a background relaunch never shows a view — see
        // ``TrailWalkSession/restoreAtLaunch(now:)``.
        if !AppLaunchEnvironment.isRunningTests, startupIssue == nil {
            walkSession.restoreAtLaunch()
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
        // A second `HikeIntentCoordinator` beside the one `OpenHikesApp`
        // registers with `AppDependencyManager`, and deliberately: the
        // coordinator owns no state of its own — it holds this recorder and
        // this container and reads the phase back — so the two cannot
        // disagree, and reaching for the registered one would mean asking
        // `AppDependencyManager` for something a test launch never registers,
        // which traps rather than returning nil.
        reminderActions = MovementReminderActions(
            recording: HikeIntentCoordinator(
                recorder: hikeRecorder,
                container: container,
                walkUnderWay: { [weak walkSession] in walkSession?.walkUnderWayTitle }
            ),
            walkSession: walkSession
        ).registerAsNotificationDelegate()
    }

    /// Where a test host's stubbed entitlement remembers its answer.
    ///
    /// UI tests already run against their own defaults suite, so that is where
    /// it goes. A unit-test host does not: both unit bundles are hosted by the
    /// app, which launches against `.standard`, and a stub publishing there
    /// would leave `purchases.lastKnownMapEntitlement` in the developer's own
    /// defaults and decide which map their *next real launch* draws. A named
    /// suite, wiped as it is handed over, keeps the write path exercised and
    /// lands nowhere that outlives the run.
    private static let testHostEntitlementSuite = "com.openhikes.testhost.entitlement"

    static func entitlementDefaults(_ launchDefaults: UserDefaults) -> UserDefaults {
        guard !AppLaunchEnvironment.isUITesting,
              let isolated = UserDefaults(suiteName: testHostEntitlementSuite)
        else { return launchDefaults }
        isolated.removePersistentDomain(forName: testHostEntitlementSuite)
        return isolated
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

    /// Re-evaluates tile auto-save after the map source changed.
    ///
    /// Only auto-save: the widget's background matching and the stored
    /// selection have nothing to do with which map is drawn, and republishing
    /// them here would spend a widget reload on a settings tap. Nor is it a
    /// selection, so a hike whose saved map was deleted stays held down.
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
        guard !AppLaunchEnvironment.isRunningTests,
              let stored = defaults.string(
                forKey: SettingsKey.lastSelectedHikeID
              ),
              let id = UUID(uuidString: stored) else { return nil }

        let descriptor = FetchDescriptor<Hike>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }
}

// In this file because ``tips`` is set nowhere else.
extension OpenHikesModel {
    /// Loads the first-run tips for this launch, once, before any view exists:
    /// TipKit has to be configured before a tip is drawn, and only once. A
    /// launch whose store failed to open gets none — see ``TipLaunch``.
    func startTips() {
        guard tips == nil else { return }
        tips = AppTips.forThisLaunch(startupIssue: startupIssue)
    }
}
