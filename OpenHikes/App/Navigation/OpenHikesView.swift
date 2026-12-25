//
//  OpenHikesView.swift
//  OpenHikes
//
//  The root view: the full-screen map, the sheet or the panel over it, and what
//  every way into the app navigates to.
//
//  The map and the sheet's screens observe the reference types it holds. Its
//  own body reads nothing that moves with a drag or a fix.
//

import OpenHikesData
import OpenHikesShared
import PhotosUI
import SwiftData
import SwiftUI

struct OpenHikesView: View {
    /// Internal, as is the state between the lint pragmas, for the extensions
    /// in `OpenHikesView+….swift`.
    @Environment(OpenHikesModel.self) var appModel
    @Environment(\.modelContext) var modelContext
    /// Holds the Home Screen quick actions this scene is handed. Absent in a
    /// preview and in a view a suite hosts.
    @Environment(HomeScreenSceneDelegate.self) private var sceneDelegate: HomeScreenSceneDelegate?

    @State private var highlight = RouteHighlight()
    @State private var walkHighlight = WalkHighlight()
    @State private var searchFailure: SearchFailure?
    @State private var hikeDeletionRefused = false
    @State private var mapController = MapController()
    @State private var displayedRouteCoordinateCache = DisplayedRouteCoordinateCache()
    @State private var routeStyle = RouteStyle()

    @State private var sheetMetrics = SheetMetrics()
    @State private var mapControls = MapControlModals()
    @State private var photoPins = PhotoMapPinController()

    // swiftlint:disable private_swiftui_state
    /// The hike whose route the map draws.
    @State var selectedHike: Hike?
    @State var sheet = SheetPresentation(photoGallery: .live())
    @State var drawnRouteTap = DrawnRouteTap()
    @State var photoCapture = PhotoCaptureController()
    @State var photoPresentation = PhotoCaptureState()
    @State var gpxTrackChoice = GPXTrackChoice()
    @State var importReport = HikeImportReport()
    @State var importSelectionGate = ImportSelectionGate()
    @State var didProcessLaunchFixture = false
    // swiftlint:enable private_swiftui_state

    /// The flag, never the size class or the window's size it comes from: see
    /// ``SheetLayoutReader``.
    private var usesSidePanel: Bool { sheet.layout == .sidePanel }

    /// The map drawn: see ``MapChoice``. Read, like the two below, from
    /// ``StoredSettings`` and never as `@AppStorage`, which would re-run this
    /// view on every write to its defaults.
    private var tileProviderID: String { appModel.storedSettings.tileProviderID }
    private var showsHikingRoutes: Bool { appModel.storedSettings.showsHikingRoutes }

    var savePhotosToLibrary: Bool { appModel.storedSettings.savesPhotosToLibrary }

    private var displayedRoute: DisplayedRoute? {
        DisplayedRoute.forSelection(
            selectedHike,
            cache: displayedRouteCoordinateCache,
            recordingPresented: sheet.isRecordingPresented
                || selectedHike?.belongsToActiveRecording(
                    currentHikeID: currentRecordingHikeID
                ) == true
        )
    }

    private var selectedHikeState: SelectedHikeState? {
        selectedHike.map { hike in
            SelectedHikeState(
                id: hike.id,
                isRecording: hike.isRecording,
                isRecorderOwned: hike.id == currentRecordingHikeID
            )
        }
    }

    var currentRecordingHikeID: UUID? {
        appModel.hikeRecorder.currentHike?.id
    }

    private var selectedTrailSubject: WeatherSubject? {
        guard let hike = selectedHike, let route = displayedRoute else { return nil }
        return .trail(id: hike.id, name: hike.displayTitle, along: route.coordinates)
    }

    private var activeBase: MapBase { TileProvider.provider(id: tileProviderID).renderedBase }

    var body: some View {
        // Every observable read here re-runs this whole body. What moves by
        // itself while the map is up is the weather badge's state and the
        // recorder's current hike. Never read `locationManager.coordinate`,
        // which moves with every fix, `weatherFocus.subject`, or the recorder's
        // phase, which moves at every pause and which ``WeatherFocusModifier``
        // reads in a body of its own.
        //
        // A `ZStack`, because an overlay on the map would inherit its
        // `.ignoresSafeArea()` and stand under the Dynamic Island, on the
        // panel's own edge in landscape. At the top, so that the panel's search
        // field stays put while its height follows what is typed: see
        // ``SidePanelFit``.
        ZStack(alignment: .topLeading) {
            mapSurface
            if usesSidePanel {
                MapSidePanel(fit: sheet.panelFit) { mapSheet() }
            }
        }
            .overlay(alignment: .topLeading) {
                if appModel.weatherManager.state != .idle {
                    WeatherBadge(
                        state: appModel.weatherManager.state,
                        chrome: activeBase.chrome
                    ) {
                        mapControls.showsWeatherDetail = true
                    }
                        .padding(
                            .leading,
                            WeatherBadge.leadingPadding
                                + (usesSidePanel ? MapSidePanelLayout.mapInset : 0)
                        )
                        .padding(.top, WeatherBadge.topPadding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .overlay {
                WalkStartedPill(
                    session: appModel.walkSession,
                    usesSidePanel: usesSidePanel,
                    chrome: activeBase.chrome
                ) { openHike(id: $0) }
            }
            // Both draw nothing, and keep what they read out of this body.
            .background {
                SheetLayoutReader(presentation: sheet, metrics: sheetMetrics)
            }
            .background { PhoneAppearanceReader(settings: appModel.storedSettings) }
    }

    /// Part of the body, as any `var` is: what is read here re-runs it too.
    private var mapSurface: some View {
        MapView(
            locationManager: appModel.locationManager,
            route: displayedRoute,
            routeStyle: routeStyle,
            highlight: highlight,
            walkHighlight: walkHighlight,
            routeShading: appModel.routeShading,
            recordingTrace: appModel.hikeRecorder.trace,
            sheetMetrics: sheetMetrics,
            base: activeBase,
            showsHikingRoutes: showsHikingRoutes,
            hikingRouteSquares: appModel.hikingRouteSquares,
            mapController: mapController,
            drawnRouteTap: drawnRouteTap,
            mapControls: mapControls,
            photoCapture: photoCapture,
            photoPins: photoPins,
            placePins: appModel.placePins,
            trailMaker: appModel.trailMaker,
            recordingEntry: appModel.recordingEntry,
            activityCapsule: appModel.activityCapsule,
            community: appModel.community,
            searchCompleter: appModel.searchCompleter,
            libraryLines: appModel.libraryLines,
            walk: appModel.walkSession,
            junctionGuide: appModel.junctionGuide,
            countryOutlines: appModel.offlineCountries.outlines,
            routeTrim: appModel.routeTrim,
            weatherFocus: appModel.weatherFocus,
            sidePanelInset: usesSidePanel ? MapSidePanelLayout.mapInset : 0
        )
            .equatable()
            .accessibilityIdentifier("trail-map")
            .ignoresSafeArea()
            .onAppear {
                // Before the selection: see the method.
                appModel.runLaunchSweeps(in: modelContext)
                restoreLastSelectedHike()
                claimMapTaps(mapControls: mapControls)
                photoPins.gallerySources = sheet.photoGallery.sources
                if AppLaunchEnvironment.usesLiveLocation {
                    appModel.locationManager.start()
                }
            }
            // After the first frame, which the stored reading's decode would
            // delay in ``WeatherManager``'s initializer.
            .task { appModel.weatherManager.restoreLastReading() }
            .task {
                if !AppLaunchEnvironment.isRunningTests {
                    await appModel.pollWeather()
                }
            }
            // At `.utility`, which the reads inherit, so that a long library
            // does not compete with the hiker's taps.
            .task(priority: .utility) {
                if !AppLaunchEnvironment.isHostingTests {
                    await appModel.libraryLines.follow(in: modelContext.container)
                }
            }
            .task { await importRequestedGPXFixture() }
            .task { await seedRequestedLaunchFixtures() }
            .presentsMapSheet(sheet) {
                mapSheet(
                    onSheetTopChange: { topY in
                        // Read as the sheet reports, so no input of this body.
                        sheetMetrics.report(topY: topY, atMiddleDetent: sheet.isAtMiddleDetent)
                    },
                    // Reported by the sheet, because a detent watched from here
                    // would be an input of this body.
                    onSheetDetentCommitted: { atMiddle in
                        sheetMetrics.detentCommitted(toMiddle: atMiddle)
                    }
                )
                    .presentationDetents(SheetPresentation.detents, selection: sheet.detentBinding)
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    // On iOS the sheet keeps the system's adaptive glass.
                    #if os(visionOS)
                    .presentationBackground(Color.clear)
                    #endif
                    .presentationDragIndicator(.visible)
                    .interactiveDismissDisabled()
                    .horizontalSheetToolbar()
            }
            .onOpenURL { url in
                appModel.hikeOpenRequests.forgetKept()
                openInboundURL(url)
            }
            .task { await readNavigationRequests() }
            .background {
                ActivityHaptics(recorder: appModel.hikeRecorder, walk: appModel.walkSession)
                ScreenWake(
                    recorder: appModel.hikeRecorder,
                    walk: appModel.walkSession,
                    settings: appModel.storedSettings
                )
            }
            .onChange(of: photoCapture.cameraRequest) { _, _ in
                Task { await presentCamera() }
            }
            .onChange(of: photoCapture.libraryRequest) { _, _ in
                photoPresentation.pickedPhotos = []
                photoPresentation.showLibraryPicker = true
            }
            .onChange(of: selectedHikeState) { _, _ in
                importSelectionGate.invalidate()
                // First, so that the line is read and projected off the main
                // actor before anything below spends its time. The rest is
                // handed the same read: see ``SelectedLine``.
                displayedRouteCoordinateCache.prepare(for: selectedHike, from: appModel.selectedLine)
                // A covered stretch belongs to the route it was drawn over.
                walkHighlight.clear()
                routeStyle.follow(selectedHike)
                appModel.selectedHikeDidChange(to: selectedHike)
            }
            .onChange(of: tileProviderID) { _, _ in
                appModel.tileProviderDidChange(selectedHike: selectedHike)
            }
            .onChange(of: currentRecordingHikeID) { _, id in
                importSelectionGate.invalidate()
                guard let id,
                      let hike = appModel.hikeRecorder.currentHike,
                      hike.id == id else { return }
                selectedHike = hike
                highlight.move(to: nil)
            }
            .weatherFocus(
                appModel.weatherFocus,
                trail: selectedTrailSubject,
                isRecording: { appModel.hikeRecorder.isActive },
                hiker: {
                    appModel.locationManager.coordinate
                        ?? appModel.locationManager.lastMove?.coordinate
                }
            )
    }

    /// Selects the recording that recovery has already found, or else the hike
    /// last selected.
    private func restoreLastSelectedHike() {
        if let recordingHike = appModel.hikeRecorder.currentHike {
            selectedHike = recordingHike
            highlight.move(to: nil)
            sheet.makeRoomForTheMap()
            return
        }
        guard selectedHike == nil else { return }
        selectedHike = appModel.restoreLastSelectedHike(in: modelContext)
        // The restored route is framed for the middle detent, and a launch
        // begins at the compact one.
        if selectedHike != nil { sheet.makeRoomForTheMap() }
    }
}

// MARK: - The primary surface

extension OpenHikesView {
    /// The app's primary surface, for both shapes it is drawn in. What the
    /// pickers, the map's controls and the alerts put up is attached here, to
    /// the contents, in either shape: see *The map screen* in `AGENTS.md`.
    ///
    /// The callbacks are the sheet's alone. A side panel has no top edge or
    /// detent to report.
    private func mapSheet(
        onSheetTopChange: @escaping (CGFloat) -> Void = { _ in /* no-op default */ },
        onSheetDetentCommitted: @escaping (Bool) -> Void = { _ in /* no-op default */ }
    ) -> some View {
        MapSheet(
            selectedHike: $selectedHike,
            presentation: sheet,
            highlight: highlight,
            walkHighlight: walkHighlight,
            mapController: mapController,
            photoCapture: photoCapture,
            photoPins: photoPins,
            placePins: appModel.placePins,
            trailMaker: appModel.trailMaker,
            onImportGPX: importGPX,
            onImportFailed: { importReport.failure = .file(.unreadable) },
            onSearchFailed: { failure in searchFailure = failure },
            onHikeDeletionRefused: { hikeDeletionRefused = true },
            onSheetTopChange: onSheetTopChange,
            onSheetDetentCommitted: onSheetDetentCommitted
        )
            .equatable()
            .photoCapturePickers(
                $photoPresentation,
                onCaptured: attachCapturedPhoto,
                onPicked: attachPickedPhotos
            )
            .mapControlModals(mapControls, model: appModel)
            .gpxTrackChoice(gpxTrackChoice)
            .mapScreenAlerts(
                importReport: $importReport,
                searchFailure: $searchFailure,
                startupIssue: appModel.showingStorageStartupIssue,
                photoCapture: $photoPresentation,
                refusals: MapScreenRefusals(
                    walkEnd: Bindable(appModel.recordingEntry).walkEndRefused,
                    hikeDeletion: $hikeDeletionRefused
                )
            )
            .trailDraftPhotoCopyAlert(appModel.trailMaker.photos.photoCopy)
            // Outside everything presented from here, so that the questions
            // above can put an open photograph away.
            .environment(\.photoGallery, sheet.photoGallery)
    }
}

// MARK: - Navigation requests

/// The loop outlives the body pass that started it. That is safe only while all
/// its handlers read is `@State` or an environment object, which are shared and
/// not copied into this struct.
private extension OpenHikesView {
    /// Every request, in one loop and in the order it was sent: see
    /// ``RootNavigationRequest``.
    func readNavigationRequests() async {
        appModel.activityCapsule.follow(sheet)
        await RootNavigationRequest.read { requests in
            [
                // First, because one kept from before this scene is older than
                // the quick action that opened it.
                appModel.hikeOpenRequests.links(into: requests) { .hike($0) },
                appModel.trailMaker.openRequests(into: requests, as: .maker),
                photoCapture.placeRequests(into: requests, as: .place),
                appModel.activityEndings.events(into: requests) { .ending($0) },
                appModel.hikesFoundGone.events(into: requests) { .hikeGone($0) },
                sceneDelegate?.quickActions.actions(into: requests) { .quickAction($0) },
            ].compactMap(\.self)
        } handle: { request in
            switch request {
            case .hike(let url): openInboundURL(url)
            case .maker: openMaker()
            case .place: openPlaceAdder()
            case .ending(let ending): end(ending)
            case .hikeGone(let hikeID):
                appModel.letGo(ofDeletedHike: hikeID, selectedHike: $selectedHike, sheet: sheet, highlight: highlight)
            case .quickAction(.recordHike):
                mapControls.recordFromHomeScreen(model: appModel)
            }
        }
    }

    func end(_ ending: ActivityEnding) {
        switch ending {
        case let .recordingSaved(hikeID): openHike(id: hikeID)
        case let .recordingDiscarded(hikeID):
            // The selection first, the path last: ``SheetPresentation/path``.
            var path = sheet.path
            if SheetRoute.removeDiscardedRecording(hikeID, selectedHike: &selectedHike, from: &path) {
                highlight.move(to: nil)
            }
            sheet.path = path
        case let .trailFinished(hikeID, walkID):
            guard sheet.hasRoomForFinishedWalk(
                along: hikeID,
                under: mapControls.covers,
                browsingCommunity: appModel.community.isBrowsing
            ) else { return }
            openHike(id: hikeID, showingWalk: walkID)
        case let .walkKept(hikeID, walkID): openHike(id: hikeID, showingWalk: walkID)
        }
    }

    /// Assigns the path rather than appending, so that a double tap cannot
    /// stack a second maker.
    func openMaker() {
        // The map is the maker's canvas, and would still draw a selected hike.
        selectedHike = nil
        sheet.makeRoomForTheMap()
        // The path last: see ``SheetPresentation/path``.
        sheet.path = [.trailDraft]
    }
}

// MARK: - Inbound URLs

private extension OpenHikesView {
    /// Takes a file opened from Files, AirDrop or a share sheet, or a widget's
    /// link. A file URL is never a widget's.
    private func openInboundURL(_ url: URL) {
        // An open photograph lies over whatever either one opens or asks.
        sheet.photoGallery.close(.givingWay)
        if url.isFileURL {
            openImportedFile(url)
        } else {
            openWidgetLink(url)
        }
    }

    /// A file the system opened the app for may have arrived as a copy, which
    /// is the app's to delete. The document picker's file never is. See
    /// ``GPXInbox``.
    private func openImportedFile(_ url: URL) {
        Task {
            for outcome in await importFiles([url]) where outcome.discardsSourceCopy {
                await GPXInbox.discardCopy(at: url)
            }
        }
    }

    private func openWidgetLink(_ url: URL) {
        guard let destination = TrailWidgetDeepLink.destination(from: url) else { return }
        switch destination {
        case .recording, .stopRecording:
            guard appModel.hikeRecorder.hasScreenToShow else { return }
            openRecordingScreen(selecting: appModel.hikeRecorder.currentHike)
            if destination == .stopRecording { Task { await appModel.recordingStop.ask() } }
        case .hike(let id): openHike(id: id)
        }
    }

    /// Opens the hike in place of whatever was open, or leaves its screen as it
    /// is when it is already in front. `walkID` names a walk of it to open over
    /// that.
    private func openHike(id: UUID, showingWalk walkID: UUID? = nil) {
        let walk = walkID.flatMap { walkID in
            try? modelContext.fetch(FetchDescriptor<HikeWalk>(predicate: #Predicate { $0.id == walkID })).first
        }
        if case let .hike(current)? = sheet.path.last, current.id == id {
            // A recording that started under this screen has the map's selection.
            if current.isAttached { selectedHike = current }
            if let walk { sheet.path.append(.walk(walk)) }
            return
        }

        let descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })
        // The widget can still show a hike that has been deleted.
        guard let hike = try? modelContext.fetch(descriptor).first else { return }

        if hike.belongsToActiveRecording(
            currentHikeID: currentRecordingHikeID
        ), appModel.hikeRecorder.isActive {
            openRecordingScreen(selecting: hike)
            return
        }

        // Or the search's results would stand over the hike's screen.
        sheet.searchText = ""
        selectedHike = hike
        sheet.makeRoomForTheMap()
        // The path last: see ``SheetPresentation/path``.
        sheet.path = [.hike(hike)] + (walk.map { [.walk($0)] } ?? [])
    }

    /// The recording's screen, with `hike` selected when there is one.
    private func openRecordingScreen(selecting hike: Hike?) {
        sheet.searchText = ""
        let path = SheetRoute.openRecording(hike: hike, selectedHike: &selectedHike)
        highlight.move(to: nil)
        sheet.makeRoomForTheMap()
        // The path last: see ``SheetPresentation/path``.
        sheet.path = path
    }
}

// MARK: - Launch fixtures

/// What a UI-testing launch can ask for. None of it is in a shipping build.
extension OpenHikesView {
    /// The hike is handed over and never read from the selection, which the
    /// import can have lost: see ``HikeImportBatch``.
    func seedRequestedPhotos(for hike: Hike?) async {
        #if DEBUG
        guard let hike else { return }
        await SeededPhotoFixture.attach(AppLaunchEnvironment.launch.seededPhotos, to: hike)
        #endif
    }

    func seedRequestedWalks(for hike: Hike?) {
        #if DEBUG
        guard let name = AppLaunchEnvironment.launch.seededWalkFixtureName, let hike else { return }
        SeededWalkFixture.attach(named: name, to: hike, in: modelContext, session: appModel.walkSession)
        #endif
    }

    /// The fixtures that need no imported hike, and so do not wait for one.
    func seedRequestedLaunchFixtures() async {
        #if DEBUG
        // First, so that an imported hike is newer than these and stands above
        // them in the list.
        SeededLibraryFixture.seed(
            count: AppLaunchEnvironment.launch.seededLibraryHikeCount,
            in: modelContext
        )
        if AppLaunchEnvironment.launch.seedsNearbyTrails {
            SeededLibraryFixture.seedNearbyTrails(in: modelContext)
        }
        if AppLaunchEnvironment.launch.stubsWeather {
            appModel.weatherManager.applyUITestSnapshot()
        }
        await seedRequestedRecording()
        #endif
    }

    #if DEBUG
    /// Hands the recorder's own recovery the journal a recording under way
    /// would have left. A UI-testing launch builds its recorder without
    /// automatic recovery, so it is asked here.
    private func seedRequestedRecording() async {
        guard let name = AppLaunchEnvironment.launch.seededRecordingFixtureName,
              let directory = AppLaunchEnvironment.recordingJournalDirectory(),
              await SeededRecordingFixture.write(fixture: name, into: directory) else { return }
        if AppLaunchEnvironment.launch.leavesRecordingUnreadable {
            SeededRecordingFixture.makeUnreadable(in: directory)
        }
        await appModel.hikeRecorder.recoverOpenSession(automaticallyResume: true)
    }
    #endif
}

private struct SelectedHikeState: Equatable {
    let id: UUID
    let isRecording: Bool
    let isRecorderOwned: Bool
}

extension OpenHikesModel {
    /// Dismissing the alert clears the model's own issue: a second flag could
    /// disagree with it. On the model, where a suite can reach the binding the
    /// alert has.
    var showingStorageStartupIssue: Binding<Bool> {
        Bindable(self).startupIssue.isPresent()
    }
}

/// Whether an import begun a moment ago may still take over the map and the
/// sheet once it has been parsed.
///
/// A token holds the screen it was taken at, so navigation needs no
/// ``invalidate()``. That is for what a path cannot say: the selection
/// changing, or a recording claiming it.
struct ImportSelectionGate {
    struct Token: Equatable {
        let revision: UInt64
        let selectedHikeID: UUID?
        let destination: Destination
    }

    enum Destination: Equatable {
        case root
        /// A hike's screen or one pushed over it, where the import still lands
        /// on the hike the hiker is looking at.
        case hike(UUID)
        /// Any other screen. Never folded into ``root``: a file that arrives
        /// must not take the map from a trail being drawn or a shared hike
        /// being read.
        case screen(SheetRoute)
    }

    private(set) var revision: UInt64 = 0

    func token(
        selectedHikeID: UUID?,
        path: [SheetRoute]
    ) -> Token {
        Token(
            revision: revision,
            selectedHikeID: selectedHikeID,
            destination: destination(for: path)
        )
    }

    func destination(for path: [SheetRoute]) -> Destination {
        guard let route = path.last else { return .root }
        // It stands over the recording's screen, whose map no import may take.
        if case .placesNearby = route { return .screen(.recording) }
        return route.hikeID.map(Destination.hike) ?? .screen(route)
    }

    mutating func invalidate() {
        revision &+= 1
    }

    func permits(
        token: Token,
        selectedHikeID: UUID?,
        path: [SheetRoute],
        currentRecordingHikeID: UUID?,
        recordingPresented: Bool
    ) -> Bool {
        token.revision == revision
            && token.selectedHikeID == selectedHikeID
            && token.destination == destination(for: path)
            && currentRecordingHikeID == nil
            && !recordingPresented
    }
}

#Preview {
    let container: ModelContainer
    do {
        container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
    } catch {
        preconditionFailure("Failed to create preview container: \(error)")
    }
    let model = OpenHikesModel(
        container: container,
        backgroundTracker: BackgroundTrailTracker(container: container),
        autoSaveController: AutoSaveController(),
        hikeRecorder: HikeRecorder(
            container: container,
            journalDirectory: FileManager.default.temporaryDirectory
                .appendingPathComponent("recording-preview", isDirectory: true),
            automaticallyRecovers: false
        ),
        locationManager: LocationManager(),
        // Inert, or a preview would write the App Group the hiker's widget
        // reads.
        weatherManager: WeatherManager(widgetPublisher: .inert)
    )
    return OpenHikesView()
        .environment(model)
        .modelContainer(container)
}

// MARK: - Add Place

private extension OpenHikesView {
    /// The spot is read at the tap: see
    /// ``PhotoTrailAnchor/placeCoordinate(profile:live:scrubbed:)``. The map
    /// moves onto it once the form's pin appears (`MapPlacePlacement.swift`),
    /// framed for the middle detent.
    func openPlaceAdder() {
        guard let spot = photoCapture.placeSpot() else { return }
        sheet.makeRoomForTheMap()
        // The path last: see ``SheetPresentation/path``.
        sheet.path.append(.newPlace(spot.hike, HikePlaceSpot(spot.coordinate)))
    }
}
