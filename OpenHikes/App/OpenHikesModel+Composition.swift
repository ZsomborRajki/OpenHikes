//
//  OpenHikesModel+Composition.swift
//  OpenHikes
//
//  How a launch builds the model: which SwiftData store it opens, and the
//  production choice behind each dependency. Every one has a test double
//  behind the same parameter of the designated initializer.
//
//  A factory that answers `nil` under test says so, and the flag it asks
//  decides whether UI automation is left out too.
//  ``AppLaunchEnvironment/isHostingTests`` says why a launch hosting a suite
//  must not reach a shared resource.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData
import Synchronization

// MARK: - Assembling a launch

extension OpenHikesModel {
    struct ContainerLoadResult {
        let container: ModelContainer
        let startupIssue: StorageStartupIssue?
    }

    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "Persistence"
    )

    convenience init() {
        let launchDefaults = AppLaunchEnvironment.makeDefaults()

        if AppLaunchEnvironment.isUITesting {
            do {
                let testingContainer = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
                self.init(
                    container: testingContainer,
                    parts: Self.makeUITestingDependencies(container: testingContainer, defaults: launchDefaults),
                    defaults: launchDefaults
                )
                return
            } catch {
                fatalError(
                    "OpenHikes could not create its UI-testing container: "
                        + error.localizedDescription
                )
            }
        }

        // Built here so that background relaunch services and the view
        // hierarchy share one store. The switch is read here too, because a
        // `ModelConfiguration` decides whether it mirrors when it is created,
        // before there is a coordinator to ask.
        let syncsToCloud = !AppLaunchEnvironment.isRunningTests
            && CloudSyncCoordinator.isEnabled(in: launchDefaults)
        let load = Self.loadDefaultContainer(syncsToCloud: syncsToCloud)

        self.init(
            container: load.container,
            parts: Self.makeDependencies(
                container: load.container, defaults: launchDefaults, storageIsDurable: load.startupIssue == nil
            ),
            defaults: launchDefaults,
            startupIssue: load.startupIssue,
            isSyncingThisLaunch: syncsToCloud
        )
    }

    /// The one way from a launch's parts to a model, UI tests included. What
    /// neither the recorder nor the weather needs is built here, after them.
    private convenience init(
        container: ModelContainer,
        parts: LaunchDependencies,
        defaults: UserDefaults,
        startupIssue: StorageStartupIssue? = nil,
        isSyncingThisLaunch: Bool = false
    ) {
        let shared = parts.shared
        self.init(
            container: container,
            backgroundTracker: shared.backgroundTracker,
            autoSaveController: shared.autoSave,
            hikeRecorder: parts.recorder,
            locationManager: LocationManager(manager: Self.dormantLocationSource()),
            weatherManager: parts.weatherManager,
            trailGraphProvider: parts.trailGraph,
            routingGraphProvider: parts.routingGraph,
            overpassDeadline: shared.overpassDeadline,
            movementReminders: parts.reminders,
            // Both `nil` for a launch under test that asked for neither by
            // name: the guards are inside the factories.
            communityTransport: Self.makeCommunityTransport(retryDeadline: shared.overpassDeadline),
            hikingRouteSquares: HikingRouteSquares.forThisLaunch(),
            selectedLine: shared.selectedLine,
            defaults: defaults,
            startupIssue: startupIssue,
            isSyncingThisLaunch: isSyncingThisLaunch
        )
    }

    /// The browser, with a geocoder only for a launch that has a transport and
    /// is not UI automation. A seeded database is a transport, and a scenario
    /// that names one still must not reach MapKit's network: its heading then
    /// reads *Community Hikes* on any machine.
    ///
    /// The photographs *Search this area* finds ask through the maker's source
    /// and answer to the maker's *Photos* chip, so one switch and one gate on
    /// Wikimedia cover both. See ``CommunityCommonsPhotos``.
    static func makeCommunityBrowser(
        transport: CommunityTransport?,
        blocks: CommunityBlockList,
        maker: TrailDraftController
    ) -> CommunityBrowser {
        let namesAreas = transport != nil && !AppLaunchEnvironment.isUITesting
        return CommunityBrowser(
            transport: transport?.reading,
            blockList: blocks,
            areaNames: namesAreas ? GeocodedAreaNames() : nil,
            areaPhotos: CommunityCommonsPhotos(
                source: maker.photos.source,
                filter: maker.finder.filter,
                isHidden: { [weak maker] in maker?.isEditing ?? false }
            )
        )
    }

    /// The open hike's place pins, and *Places Around Trail*'s half of the
    /// map, which asks through the maker's source and switches — one gate on
    /// Overpass and one set of kinds for every place search.
    static func makePlacePins(defaults: UserDefaults, maker: TrailDraftController) -> TrailPlacePinController {
        TrailPlacePinController(
            defaults: defaults,
            around: TrailPlacesAround(
                finder: TrailPointFinder(source: maker.finder.source, filter: maker.finder.filter)
            )
        )
    }

    /// The Pro subscription. A launch under test takes a stubbed answer and
    /// never reaches the App Store.
    static func makeProSubscription() -> ProSubscriptionStore {
        guard !AppLaunchEnvironment.isRunningTests else {
            let stub = ProSubscriptionStore(currentEntitlements: { AppLaunchEnvironment.launch.isSubscribedToPro })
            Task { await stub.refresh() }
            return stub
        }
        let store = ProSubscriptionStore()
        store.start()
        return store
    }

    static func makeAppIcons(subscription: ProSubscriptionStore) -> AppIconController {
        #if DEBUG
        if AppLaunchEnvironment.isRunningTests {
            let icon = SeededAppIcon()
            return AppIconController(
                subscription: subscription,
                application: { icon },
                subscriptionHasEnded: { false }
            )
        }
        #endif
        return AppIconController(subscription: subscription)
    }

    /// The trail maker, over the unmirrored store (``TrailDraftRecord``), and
    /// with no test guard, because UI automation needs the maker and gets it
    /// over an in-memory container.
    ///
    /// `trailGraphProvider` is the launch's routing provider, not the
    /// recorder's (``TrailGraphProviders``), except under UI automation, which
    /// has one fixture for both. With none the maker draws straight lines and
    /// offers no Hiking mode switch. Hiking asks the Walking router, the same
    /// instance and so the same cache, for a leg the graph cannot join.
    static func makeTrailMaker(
        _ container: ModelContainer,
        _ trailGraphProvider: (any TrailGraphProviding)?,
        _ overpassDeadline: OverpassRetryDeadline,
        _ defaults: UserDefaults
    ) -> TrailDraftController {
        let directions = Self.makeDirectionsRouters()
        // One places library for the search and the stops' ground.
        let placeSquares = Self.makeMakerPlaceSquares()
        let ground = Self.makeTrailStopGround(graph: trailGraphProvider, places: placeSquares)
        return TrailDraftController(
            store: TrailDraftStore(context: container.mainContext),
            router: trailGraphProvider.map { provider in
                OverpassTrailLegRouter(provider: provider, fallback: directions[.walking])
            },
            graph: trailGraphProvider,
            placeSource: Self.makeTrailPointSource(squares: placeSquares, retryDeadline: overpassDeadline),
            elevationSource: Self.makeTrailElevationSource(),
            naming: Self.makeTrailStopNaming(),
            ground: ground,
            travelRouters: directions,
            // The model's own defaults, so a UI-testing launch keeps its
            // recents in the scratch domain.
            recents: TrailStopRecents(defaults: defaults),
            placeFilter: TrailPlaceFilter(defaults: defaults),
            photos: TrailDraftPhotos(source: Self.makeTrailPhotoSource(), photoCopy: Self.makeTrailPhotoCopy()),
            // Drawing the route with a finger. It reads the maker's own graph,
            // and the places from the squares its stops are named from, so a
            // launch with neither keeps a drawn line as the stops it passes.
            tracing: TrailDraftTracing(
                tracer: TrailStrokeTracer(graph: trailGraphProvider, places: ground as? any TrailLinePlaceReading)
            )
        )
    }

    /// Under test every request answers that there is no route, unless the
    /// launch asked for the live service by name
    /// (``AppLaunchEnvironment/stubsMakerServices``).
    static func makeDirectionsRouters() -> [TrailTravelMode: any TrailLegRouting] {
        var routers: [TrailTravelMode: any TrailLegRouting] = [:]
        for mode in TrailTravelMode.allCases where mode != .hiking {
            if AppLaunchEnvironment.stubsMakerServices {
                routers[mode] = DirectionsTrailLegRouter(mode: mode, calculate: { _, _ in [] })
            } else {
                routers[mode] = DirectionsTrailLegRouter(mode: mode)
            }
        }
        return routers
    }

    /// What names a stop put down by a tap, or `nil` for a launch under test.
    /// MapKit answers with whatever is under the runner's simulated
    /// coordinate, so a suite would assert on Apple's map data. Without it a
    /// stop reads its role, which `TrailMakerUITests` finds rows by.
    ///
    /// `nil` rather than a stub, so that nothing is queued: see
    /// ``TrailStopNamer/canAsk``.
    static func makeTrailStopNaming() -> (any TrailStopNaming)? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return MapKitTrailStopNaming()
    }

    /// Where the heights of a line with none come from: the elevation squares,
    /// or `nil` for a launch under test that did not ask for them by name
    /// (``AppLaunchEnvironment/stubsMakerServices``).
    ///
    /// `nil` rather than ``DormantElevationSource``, so that no debounce is
    /// scheduled: see ``TrailDraftElevation/isAvailable``.
    static func makeTrailElevationSource() -> (any CuratedElevationSourcing)? {
        guard !AppLaunchEnvironment.stubsMakerServices else { return nil }
        return ElevationSquareLibrary.live
    }
}

// MARK: - The watch

extension OpenHikesModel {
    /// The link to a paired Apple Watch, or `nil` under test, UI automation
    /// included: `WCSession` has one delegate slot, and a walk that arrived
    /// mid-suite would be written into the host's store.
    ///
    /// `storageIsDurable` is false for a launch on the in-memory fallback,
    /// which must not take a walk from the watch
    /// (``WatchSessionCoordinator/keep(_:)``).
    static func makeWatchLink(
        container: ModelContainer,
        recorder: HikeRecorder,
        defaults: UserDefaults,
        storageIsDurable: Bool
    ) -> WatchSessionCoordinator? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        let health = HikeWorkoutAccess(recorder: recorder, container: container, defaults: defaults)
        // The recorder's trail graph, which a walk's junction warnings read
        // too, so a trail's junctions on the watch are the phone's.
        return WatchSessionCoordinator(
            container: container,
            defaults: defaults,
            healthExport: health.map { WatchWalkHealthExport(health: $0) },
            trailGraph: recorder.trailGraphProvider,
            storageIsDurable: storageIsDurable
        )
    }
}

// MARK: - Opening the store

extension OpenHikesModel {
    private static func loadDefaultContainer(syncsToCloud: Bool) -> ContainerLoadResult {
        do {
            return try loadContainer(
                persistent: {
                    try ModelContainer.openHikes(syncsToCloud: syncsToCloud)
                },
                fallback: {
                    try ModelContainer.openHikes(isStoredInMemoryOnly: true)
                }
            )
        } catch {
            let msg = "Neither the persistent nor temporary SwiftData store"
                + " could be opened: \(error.localizedDescription)"
            logger.fault("\(msg, privacy: .public)")
            fatalError("OpenHikes could not create a SwiftData container.")
        }
    }

    static func loadContainer(
        persistent: () throws -> ModelContainer,
        fallback: () throws -> ModelContainer
    ) throws -> ContainerLoadResult {
        do {
            return ContainerLoadResult(
                container: try persistent(),
                startupIssue: nil
            )
        } catch {
            let msg = "The persistent SwiftData store could not be opened;"
                + " using temporary storage for this launch: \(error.localizedDescription)"
            logger.error("\(msg, privacy: .public)")
            return ContainerLoadResult(
                container: try fallback(),
                startupIssue: StorageStartupIssue(
                    underlyingDescription: error.localizedDescription
                )
            )
        }
    }
}

// MARK: - Recording composition

private extension OpenHikesModel {

    /// The app's real recorder, with its system-backed sensors and the live
    /// tile network policy.
    static func makeRecorder(
        container: ModelContainer,
        storageIsDurable: Bool,
        source: any RecordingLocationSource,
        trailGraphProvider: any TrailGraphProviding,
        defaults: UserDefaults,
        liveActivityController: HikeLiveActivityController?,
        movementReminders: MovementReminderController? = nil,
        workoutWriter: (any HikeWorkoutWriting)? = nil,
        weatherState: @escaping () -> WeatherBadgeState = { .idle }
    ) -> HikeRecorder {
        HikeRecorder(
            container: container,
            source: source,
            elevationSource: SystemRecordingElevationSource(),
            motionSource: SystemRecordingMotionSource(),
            trailGraphProvider: trailGraphProvider,
            distanceEvidenceSource: SystemPedometerDistanceSource(),
            // A trail graph is fetched over the same connection as a tile, so
            // it answers to the same rules. See ``TileNetworkPolicy``.
            trailGraphNetworkDecision: { purpose in
                TileCache.shared.networkDecision(for: purpose)
            },
            defaults: defaults,
            sharedStateStore: AppGroupRecordingSharedStateStore(),
            liveActivityController: liveActivityController,
            movementReminders: movementReminders,
            workoutWriter: workoutWriter,
            weatherState: weatherState,
            // Not under test, for the reason ``makeTrailStopNaming()`` gives.
            placeNames: AppLaunchEnvironment.isRunningTests ? nil : GeocodedRecordingPlaceNames(),
            storageIsDurable: storageIsDurable,
            autoPauseEvidence: makeAutoPauseEvidence()
        )
    }

    /// The app's one movement-reminder controller, or `nil` under test, UI
    /// automation included: notification authorization is asked for at the
    /// first pause, and a UI test cannot tap its way past a system alert.
    ///
    /// The hiker's switch is not read here but on every decision, so turning
    /// reminders off mid-hike stops the next one. See
    /// ``MovementReminderController/isEnabled``.
    static func makeMovementReminderController(
        defaults: UserDefaults
    ) -> MovementReminderController? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return MovementReminderController(
            notifier: SystemMovementReminderNotifier(),
            defaults: defaults
        )
    }

    /// The app's one Live Activity controller, or `nil` for a launch hosting a
    /// suite. UI automation keeps it, because an activity is part of what it
    /// tests.
    ///
    /// The recorder and the trail tracker share it, because only something
    /// that sees both can hold the rule that a recording outranks a followed
    /// trail.
    static func makeLiveActivityController(
        defaults: UserDefaults
    ) -> HikeLiveActivityController? {
        guard !AppLaunchEnvironment.isHostingTests else { return nil }
        return HikeLiveActivityController(
            presenter: SystemHikeActivityPresenter(),
            defaults: defaults
        )
    }

    /// The Health writer, or `nil` under test, UI automation included: a
    /// workout is a real record in the developer's own Health store. `nil`
    /// means the export does not happen.
    static func makeWorkoutWriter() -> (any HikeWorkoutWriting)? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        guard HealthKitWorkoutWriter.isAvailable else { return nil }
        return HealthKitWorkoutWriter()
    }

    /// The location stack for a launch that must not have one, or `nil` when
    /// this launch should build the real `CLLocationManager`.
    ///
    /// A fresh instance per call, because the foreground feed and the
    /// background tracker hold separate managers: see
    /// ``BackgroundTrailTracker``. It asks
    /// ``AppLaunchEnvironment/usesLiveLocation``, as ``OpenHikesView`` does
    /// before calling `start()`, so that the two cannot disagree.
    static func dormantLocationSource() -> DormantLocationSource? {
        AppLaunchEnvironment.usesLiveLocation ? nil : DormantLocationSource()
    }

    /// The one owner of this app's significant-change registration.
    /// ``BackgroundTrailTracker`` and the recorder's location source each have
    /// a manager of their own and cannot see each other, but the registration
    /// is one thing the app holds. Its manager is never a consumer's.
    static func makeSignificantLocationRegistration() -> SignificantLocationRegistration {
        SignificantLocationRegistration(monitor: Self.dormantLocationSource())
    }

    /// Auto-save, wired to the hiker's switch and the selected map. Both are
    /// read on each call, so a change made on *Map Modes* or in Settings
    /// counts from the next announcement. The hiking-routes layer is drawn
    /// from squares and saves nothing.
    static func makeAutoSaveController(defaults: UserDefaults, lines: SelectedLine) -> AutoSaveController {
        AutoSaveController(
            lines: lines,
            isSwitchedOn: { defaults.isOn(.autoSaveTiles) },
            // The phone's appearance is beside the point: a map drawn from
            // tiles is so in both.
            mapRendersTiles: { !TileProvider.provider(id: MapChoice(in: defaults).providerID).usesSystemBaseMap }
        )
    }
}

// MARK: - UI-test seams

/// The refusals a UI-testing launch can ask for.
extension OpenHikesModel {
    /// The recorder's save, refused once when the launch asked for it, because
    /// no sequence of taps can make the store say no.
    ///
    /// Only the save that ends a recording is refused, the one that has
    /// flipped `isRecording` off. Failing an earlier one leaves nothing to
    /// retry (``HikeRecorder/canRetrySave``). And only once, so that the retry
    /// can succeed.
    static func uiTestingSave() -> (ModelContext) throws -> Void {
        guard AppLaunchEnvironment.launch.failsFirstSave else {
            return { context in try context.save() }
        }
        let hasFailed = Mutex(false)
        return { context in
            let finalizesRecording = (
                context.insertedModelsArray + context.changedModelsArray
            ).contains { model in
                (model as? Hike).map { !$0.isRecording } ?? false
            }
            let shouldFail = hasFailed.withLock { failed in
                guard finalizesRecording, !failed else { return false }
                failed = true
                return true
            }
            guard !shouldFail else {
                throw CocoaError(.fileWriteUnknown)
            }
            try context.save()
        }
    }
}

// MARK: - What a launch is made of

private extension OpenHikesModel {
    /// What every launch builds the same way before its recorder, UI tests
    /// included.
    struct SharedDependencies {
        /// One for the launch, because Overpass sees one address behind the
        /// trail graphs, the Community search and the place search: a `429`
        /// any of them earns stops the rest. See ``OverpassRetryDeadline``.
        let overpassDeadline = OverpassRetryDeadline()
        let liveActivities: HikeLiveActivityController?
        let significantLocationRegistration: SignificantLocationRegistration
        /// One for every reader of the selected line, the tracker, auto-save
        /// and the map, so the selection reads it once rather than once each.
        /// See ``SelectedLine``.
        let selectedLine = SelectedLine()
        let backgroundTracker: BackgroundTrailTracker
        let autoSave: AutoSaveController

        init(container: ModelContainer, defaults: UserDefaults) {
            liveActivities = OpenHikesModel.makeLiveActivityController(defaults: defaults)
            significantLocationRegistration = OpenHikesModel.makeSignificantLocationRegistration()
            backgroundTracker = BackgroundTrailTracker(
                container: container,
                monitor: significantLocationRegistration.client(
                    for: .trailMatching,
                    monitor: OpenHikesModel.dormantLocationSource()
                ),
                defaults: defaults,
                liveActivityController: liveActivities,
                lines: selectedLine
            )
            autoSave = OpenHikesModel.makeAutoSaveController(defaults: defaults, lines: selectedLine)
        }
    }

    /// One launch: what every launch shares, and what the two kinds build
    /// differently.
    struct LaunchDependencies {
        let shared: SharedDependencies
        let recorder: HikeRecorder
        let weatherManager: WeatherManager
        let trailGraph: (any TrailGraphProviding)?
        /// The trail maker's graph. `nil` has the maker read ``trailGraph``.
        var routingGraph: (any TrailGraphProviding)?
        var reminders: MovementReminderController?
    }

    static func makeDependencies(
        container: ModelContainer,
        defaults: UserDefaults,
        storageIsDurable: Bool
    ) -> LaunchDependencies {
        let shared = SharedDependencies(container: container, defaults: defaults)
        let graphs = Self.makeTrailGraphProviders(retryDeadline: shared.overpassDeadline)
        let reminders = Self.makeMovementReminderController(defaults: defaults)
        // Not on the UI-testing path below, because naming a forecast's place
        // reaches MapKit's network. A launch without it heads the detail sheet
        // with the subject's own name.
        let weatherManager = WeatherManager(
            store: WeatherReadingStore(defaults: defaults),
            placeNames: GeocodedWeatherPlaceNames(),
            // An instance of its own, because an alert shares only the
            // transport with the movement reminders. The policy behind an
            // alert is ``WeatherAlertWatch``.
            notifier: AppLaunchEnvironment.isRunningTests
                ? nil
                : SystemMovementReminderNotifier(),
            // A suite would otherwise publish into the App Group file the
            // widget suites assert on, and spend WidgetKit reloads. See
            // ``WeatherWidgetPublisher/inert``.
            widgetPublisher: AppLaunchEnvironment.isRunningTests ? .inert : .system
        )
        let recorder = Self.makeRecorder(
            container: container,
            storageIsDurable: storageIsDurable,
            source: SystemRecordingLocationSource(registration: shared.significantLocationRegistration),
            trailGraphProvider: graphs.trails,
            defaults: defaults,
            liveActivityController: shared.liveActivities,
            movementReminders: reminders,
            workoutWriter: Self.makeWorkoutWriter(),
            // Read once per saved hike, for its Health workout, so the weather
            // manager is built before the recorder.
            weatherState: { [weak weatherManager] in weatherManager?.state ?? .idle }
        )

        return LaunchDependencies(
            shared: shared,
            recorder: recorder,
            weatherManager: weatherManager,
            trailGraph: graphs.trails,
            routingGraph: graphs.routing,
            reminders: reminders
        )
    }

    /// The UI-testing path's dependencies: a recorder with a test save seam,
    /// no automatic recovery and a journal directory the launch names, and a
    /// bundled trail graph or none.
    static func makeUITestingDependencies(
        container: ModelContainer,
        defaults: UserDefaults
    ) -> LaunchDependencies {
        let shared = SharedDependencies(container: container, defaults: defaults)
        let graphProvider = AppLaunchEnvironment.launch.trailGraphFixtureName.flatMap { name in
            BundledTrailGraphProvider(fixtureName: name)
        }
        let recorder = HikeRecorder(
            container: container,
            saveModelContext: Self.uiTestingSave(),
            source: SystemRecordingLocationSource(registration: shared.significantLocationRegistration),
            trailGraphProvider: graphProvider,
            defaults: defaults,
            liveActivityController: shared.liveActivities,
            journalDirectory: AppLaunchEnvironment.recordingJournalDirectory(),
            autoPausePolicy: Self.uiTestingAutoPausePolicy(),
            automaticallyRecovers: false
        )
        // `applyUITestSnapshot` moves the badge, which would otherwise write
        // this run's fixture into the real App Group and spend WidgetKit
        // reloads on it.
        let weatherManager = WeatherManager(
            store: WeatherReadingStore(defaults: defaults),
            widgetPublisher: .inert
        )

        return LaunchDependencies(
            shared: shared,
            recorder: recorder,
            weatherManager: weatherManager,
            trailGraph: graphProvider
        )
    }
}

// MARK: - Walk composition

extension OpenHikesModel {
    /// The walk session. It asks the recorder which hike is a draft and
    /// whether a recording is under way, and the weather manager what the
    /// light is doing. Under way is `isActive`, as it is for the reminder
    /// controller, so that a walk and its reminders agree.
    static func makeWalkSession(
        _ container: ModelContainer,
        _ tracker: BackgroundTrailTracker,
        _ reminders: MovementReminderController?,
        _ recorder: HikeRecorder,
        _ weather: WeatherManager
    ) -> TrailWalkSession {
        let session = TrailWalkSession(
            context: container.mainContext,
            tracker: tracker,
            reminders: reminders,
            activeRecordingHikeID: { [weak recorder] in recorder?.currentHike?.id },
            daylight: { [weak weather] in weather?.daylight(forWalkOn: $0, at: $1, asOf: $2) }
        )
        session.hasActiveRecording = { [weak recorder] in recorder?.isActive ?? false }
        return session
    }

    /// The question a walk's Ends ask, told of every walk the session keeps:
    /// see ``WalkEndQuestion/walkWasKept(_:)``.
    static func makeWalkEnd(
        walks session: TrailWalkSession,
        endings: EventFeed<ActivityEnding>,
        review: AppReviewPrompt?,
        feel: @escaping (HapticMoment) -> Void = { $0.play() }
    ) -> WalkEndQuestion {
        let question = WalkEndQuestion(session: session, endings: endings, review: review, feel: feel)
        session.walkWasKept = { [weak question] in question?.walkWasKept($0) }
        return question
    }
}
