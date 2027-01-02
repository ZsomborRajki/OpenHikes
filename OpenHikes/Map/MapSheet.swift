//
//  MapSheet.swift
//  OpenHikes
//
//  The persistent bottom sheet: a search field, and the hikes under it once
//  it is raised past the compact detent.
//

import MapKit
import OpenHikesData
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct MapSheet: View {
    private static let topPadding: CGFloat = 18
    /// How close the search field and the settings button come before their glass
    /// merges: under the 10-point gap between them, so they are two at rest.
    private static let chromeGlassSpacing: CGFloat = 8

    @Binding var selectedHike: Hike?
    /// Where the sheet rests and what is pushed into it. Handed over by
    /// reference, so a push re-evaluates neither the root view nor this one.
    var presentation: SheetPresentation

    /// What is typed in the search field, for the actions, which read it when
    /// they run. Never read it in ``body`` or in anything inlined into it: each
    /// keystroke would be a pass of the navigation stack. ``MapSearchField`` and
    /// ``MapSearchQuery`` read it in views of their own.
    private var searchText: String {
        get { presentation.searchText }
        nonmutating set { presentation.searchText = newValue }
    }

    var highlight: RouteHighlight
    var walkHighlight: WalkHighlight
    var mapController: MapController
    var photoCapture: PhotoCaptureController
    var photoPins: PhotoMapPinController
    var placePins: TrailPlacePinController
    var trailMaker: TrailDraftController

    var onImportGPX: ([URL]) -> Void = { _ in /* no-op default */ }
    /// The document picker failed to produce a file at all.
    var onImportFailed: () -> Void = { /* no-op default */ }
    /// A place search reached MapKit and came back with an error.
    var onSearchFailed: (SearchFailure) -> Void = { _ in /* no-op default */ }
    /// The store refused a hike's deletion, and put it all back.
    var onHikeDeletionRefused: () -> Void = { /* no-op default */ }
    /// Reports the sheet's top edge (global Y) as it is dragged.
    var onSheetTopChange: (CGFloat) -> Void = { _ in /* no-op default */ }
    /// Reports the sheet coming to rest at, or leaving, its middle detent, the
    /// only one the map learns a resting height for.
    var onSheetDetentCommitted: (Bool) -> Void = { _ in /* no-op default */ }

    @Environment(OpenHikesModel.self) var appModel
    @FocusState private var searchFocused: Bool
    @State private var showImporter = false
    @State private var showSettings = false
    /// The removal request that is up. Held here because the delete dialog that
    /// offers it dismisses itself at the tap, and would take a sheet presented
    /// from its own view down with it.
    @State private var withdrawal: CommunityWithdrawal?
    @State private var searchTask: Task<Void, Never>?

    /// The model's, because the map tells it where the hiker is looking.
    private var completer: SearchCompleter {
        appModel.searchCompleter
    }

    private var autoSave: AutoSaveController {
        appModel.autoSaveController
    }

    var hikeRecorder: HikeRecorder {
        appModel.hikeRecorder
    }

    var body: some View {
        // Reads no `Hike`, `path` or `detent`. Every screen is pushed into this
        // stack, so a slider that writes to a hike, or a push two screens deep,
        // would re-evaluate it. The flags read below are coarse on purpose: see
        // ``SheetPresentation``.
        NavigationStack(path: presentation.pathBinding) {
            VStack(spacing: 0) {
                searchChrome
                MapSearchQuery(presentation: presentation) { query in
                    MapSheetHikes(
                        searchText: query,
                        isSearchFocused: searchFocused,
                        isCompact: presentation.isCompact,
                        completer: completer,
                        recorder: hikeRecorder,
                        walkSession: appModel.walkSession,
                        community: appModel.community,
                        review: appModel.communityReview,
                        settings: appModel.storedSettings,
                        history: presentation.history,
                        libraryLines: appModel.libraryLines,
                        selectedHike: selectedHike,
                        onOpen: open,
                        onSelectResult: select,
                        onSelectCompletion: select,
                        onSubmitQuery: performSearch,
                        onSelectListing: select,
                        onSelectPending: { presentation.path.append(.pendingSubmission($0)) },
                        onSelectPendingPhotos: { presentation.path.append(.pendingPhotos($0)) },
                        onOpenTotals: { presentation.path.append(.totals) },
                        onOpenWalk: openWalk,
                        onDelete: delete,
                        onWithdraw: { withdrawal = $0 },
                        onImport: presentImporter
                    )
                        // The closures are new on every pass, so without this each
                        // one would redraw every row.
                        .equatable()
                }
            }
            // ``MapSidePanel`` is no presentation, so there the stack draws an
            // opaque background unless it is cleared.
            .containerBackground(.clear, for: .navigation)
            // The root of the stack, for the side panel's height.
            .sidePanelScreen(depth: 0)
            .navigationDestination(for: SheetRoute.self, destination: pushedScreen)
            // The sheet's own screen has no navigation bar, and says so outright.
            // Left to be inferred, the answer is wrong after a pushed screen that
            // has a title is popped from inside a dialog's dismissal: its bar
            // stays behind, 54 empty points above the search field.
            .toolbar(.hidden, for: .navigationBar)
            // At the stack level, so it is resolved before any push and the
            // large-title bar does not flick in.
            .navigationBarTitleDisplayMode(.inline)
        }
        .accessibilityIdentifier("map-sheet")
        // Every modal here is presented from inside the sheet's contents:
        // attached beside the sheet, it would never present.
        .gpxFileImporter(isPresented: $showImporter, onImport: onImportGPX, onFailed: onImportFailed)
        .sheet(item: $withdrawal) { CommunityWithdrawalSheet(withdrawal: $0) }
        .sheet(isPresented: $showSettings) {
            SettingsView(
                autoSave: appModel.autoSaveController,
                backgroundTracker: appModel.backgroundTracker,
                locationManager: appModel.locationManager,
                blocks: appModel.communityBlocks,
                cloudSync: appModel.cloudSync,
                proSubscription: appModel.proSubscription,
                appIcons: appModel.appIcons
            )
        }
        // The words still in the field are asked again, because the map may have
        // moved since and routes are found around the map. Over the same map it
        // asks nothing: see ``CommunityTitleSearch/search(matching:)``.
        .onChange(of: searchFocused) { _, focused in
            if focused {
                withAnimation { presentation.detent = .large }
                appModel.community.titleSearch.search(matching: presentation.searchText)
            }
        }
        // A modifier of its own, so this body reads neither flag.
        .modifier(PushedScreenReport(
            presentation: presentation,
            photoCapture: photoCapture,
            photoPins: photoPins,
            placePins: placePins,
            trailMaker: trailMaker
        ))
        .modifier(RecordingStartFollow(
            recorder: hikeRecorder,
            presentation: presentation,
            mapController: mapController
        ))
        .onTopEdgeChange(perform: onSheetTopChange)
        .modifier(SheetDetentReport(
            presentation: presentation,
            onMiddleChanged: onSheetDetentCommitted,
            onLowered: { if searchFocused { searchFocused = false } }
        ))
        .onDisappear {
            searchTask?.cancel()
            searchTask = nil
        }
    }

    /// The search field and the settings button, in one container, so they sample
    /// the map behind them once and their glass blends as they meet.
    private var searchChrome: some View {
        GlassStack(spacing: Self.chromeGlassSpacing) {
            HStack(spacing: 10) {
                searchField
                settingsButton
            }
        }
            .padding(.horizontal)
            .padding(.top, Self.topPadding)
    }

    private var searchField: some View {
        MapSearchField(
            presentation: presentation,
            completer: completer,
            titleSearch: appModel.community.titleSearch,
            isFocused: $searchFocused,
            onSubmit: performSearch,
            onClear: clearSearch
        )
    }

    private func clearSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchText = ""
    }

    /// The glass is the button style's own rather than a background under a
    /// `.plain` button, so it has the style's press response.
    private var settingsButton: some View {
        Button {
            searchFocused = false
            showSettings = true
        } label: {
            Image(systemName: "gearshape")
                .font(.title2)
                .foregroundStyle(.secondary)
                .minimumTapTarget()
        }
        .glassButtonStyle()
        .buttonBorderShape(.circle)
        .accessibilityLabel("Profile and settings")
        .accessibilityIdentifier("settings-button")
    }

    /// Somebody else's hike, or nothing on a launch that must not reach CloudKit:
    /// see ``OpenHikesModel/makeCommunityTransport(retryDeadline:)``.
    @ViewBuilder
    private func communityHikeDestination(_ listing: CommunityListing) -> some View {
        if let transport = appModel.communityTransport?.reading {
            CommunityHikeView(
                // Kept until the route is popped, so the screen a turn of the phone
                // builds in the other host is the same visit.
                session: presentation.communityPreview(of: listing),
                transport: transport,
                blockList: appModel.communityBlocks,
                // Written by the screen, never read by it.
                browser: appModel.community,
                review: appModel.communityReview,
                // Replaces the whole path: backing out of a hike that is now in
                // the library must not land on a screen offering to add it.
                onImport: { openImported($0, from: listing) },
                // The block has already taken this hike's row out of the list.
                // The refresh is for when it took every row with it.
                onBlock: {
                    appModel.community.refreshAfterBlock()
                    presentation.leave(.communityHike(listing))
                },
                onOpenPhoto: { photos, index in openGallery(of: listing, photos: photos, at: index) },
                // Asked while the screen is going, to tell the hiker leaving from
                // a push over it or a turn of the phone: only a pop has taken the
                // route out of the path by then.
                remainsPushed: { presentation.isPresentingCommunityHike(listing) },
                trailGraphProvider: appModel.trailGraphProvider
            )
            // One screen per listing. A pin tapped over an open preview replaces
            // `[A]` with `[B]` in place, and without this the stack hands B to
            // A's view, whose `@State` still holds A and whose `.task` never runs
            // again.
            .id(listing.id)
        }
    }

    @ViewBuilder
    private func navigationDestinationView(for route: SheetRoute) -> some View {
        // swiftlint:disable:previous cyclomatic_complexity
        // The rule counts each case as a branch, and this is a list.
        switch route {
        case let .commonsPhoto(photo): commonsPhotoDestination(photo, route: route)
        case let .commonsPhotos(photos): commonsPhotosDestination(photos, route: route)
        case let .communityHike(listing): communityHikeDestination(listing)
        case let .hike(hike): hikeDestination(hike)
        case let .newPlace(hike, spot):
            placeAdderDestination(
                at: spot,
                on: hike,
                session: presentation.session(for: route) { HikePlaceAdderSession() }
            )
        case .offlineCountries: offlineCountriesDestination(for: route)
        case let .pendingPhotos(pending): pendingPhotosDestination(pending)
        case let .pendingSubmission(pending): pendingSubmissionDestination(pending)
        case let .place(hike, placeID):
            placeDestination(placeID, of: hike, session: presentation.session(for: route) { HikePlaceEditSession() })
        case let .placesAround(hike):
            placesAroundDestination(of: hike, search: presentation.session(for: route) { HikePlacesAroundSearch() })
        case let .placesNearby(hike):
            placesNearbyDestination(of: hike, session: presentation.session(for: route) { HikePlacesNearbySession() })
        case .recording: recordingDestination
        case let .routeEdit(hike): routeEditDestination(of: hike, route: route)
        case let .routeStyle(hike): RouteStyleView(hike: hike)
        case .totals: LibraryTotalsView(onOpenHike: openRecord)
        case .trailDraft: trailDraftDestination
        case let .walk(walk): walkDestination(walk, route: route)
        }
    }
}

// MARK: - The pushed screens

private extension MapSheet {
    /// A destination on the sheet's own glass, which a pushed screen would
    /// otherwise cover with the stack's opaque background.
    func pushedScreen(for route: SheetRoute) -> some View {
        // `nil` on the pass a pop makes for the screen it is taking away, whose
        // route has already left the path.
        let index = presentation.path.firstIndex(of: route)
        return navigationDestinationView(for: route)
            .containerBackground(.clear, for: .navigation)
            // Whose claim on the map's pins and camera pill is in force: see
            // ``ScreenClaims``.
            .environment(\.sheetDepth, (index ?? 0) + 1)
            // Whose height the side panel takes.
            .sidePanelScreen(depth: index.map { $0 + 1 })
    }
}

// MARK: - The hike

private extension MapSheet {
    func hikeDestination(_ hike: Hike) -> some View {
        HikeDetailView(
            hike: hike,
            highlight: highlight,
            mapController: mapController,
            autoSave: appModel.autoSaveController,
            settings: appModel.storedSettings,
            locationManager: appModel.locationManager,
            backgroundTracker: appModel.backgroundTracker,
            selectedLine: appModel.selectedLine,
            lineStoreWatch: appModel.selectedLineStoreWatch,
            trailGraphProvider: appModel.trailGraphProvider,
            routeShading: appModel.routeShading,
            walkSession: appModel.walkSession,
            photoCapture: photoCapture,
            photoPins: photoPins,
            placePins: placePins,
            communityTransport: appModel.communityTransport?.publishing,
            hikeLinks: appModel.hikeLinks,
            watchLink: appModel.watchLink,
            savedHikes: appModel.savedHikes(in:),
            onOpenPhoto: { photo in openGallery(of: hike, at: photo.id) },
            onOpenPlace: { placeID in openPlace(placeID, of: hike) },
            onFindPlaces: { presentation.path.append(.placesAround(hike)) },
            onOpenWalk: { walk in presentation.path.append(.walk(walk)) },
            onZoomToRoute: presentation.makeRoomForTheMap,
            onDelete: deleteFromItsScreen,
            onWithdraw: { withdrawal = $0 },
            isSheetCompact: presentation.isCompact,
            interaction: presentation.hikeInteraction(for: hike)
        )
        // A push over the hike runs this builder again, and the closures
        // make every copy a new view: see `HikeDetailView+Equatable.swift`.
        .equatable()
    }
}

/// The detent reports move the controls and dismiss a focused search. Reading
/// either flag in the sheet itself would also rebuild the navigation stack.
private struct SheetDetentReport: ViewModifier {
    let presentation: SheetPresentation
    let onMiddleChanged: (Bool) -> Void
    let onLowered: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: presentation.isFullHeight) { _, isFullHeight in
                if !isFullHeight { onLowered() }
            }
            .onChange(of: presentation.isAtMiddleDetent) { _, atMiddle in
                onMiddleChanged(atMiddle)
            }
    }
}

// MARK: - The recorder

private extension MapSheet {
    var recordingDestination: some View {
        RecordingView(
            recorder: appModel.hikeRecorder,
            entry: appModel.recordingEntry,
            stopQuestion: appModel.recordingStop,
            mapController: mapController,
            claimsFirstFraming: { presentation.claimsFirstFraming(of: .recording) },
            photoCapture: photoCapture,
            photoPins: photoPins,
            onOpenPhoto: { hike, photo in openGallery(of: hike, at: photo.id) },
            placePins: placePins,
            placeSource: appModel.placeSource,
            onOpenPlace: { hike, placeID in openPlace(placeID, of: hike) },
            onAddOwnPlace: { hike, coordinate in addPlace(at: HikePlaceSpot(coordinate), to: hike) },
            onFindPlacesNearby: { hike in presentation.path.append(.placesNearby(hike)) }
        )
    }
}

// MARK: - The maker

private extension MapSheet {
    var trailDraftDestination: some View {
        TrailDraftView(
            maker: trailMaker,
            completer: completer,
            mapController: mapController,
            locationManager: appModel.locationManager,
            claimsFirstFraming: { presentation.claimsFirstFraming(of: .trailDraft) },
            onClose: closeTrailDraft,
            onSaved: showSavedHike
        )
    }
}

// MARK: - Actions

private extension MapSheet {
    func delete(_ hike: Hike, among hikes: [Hike]) {
        // An abandoned draft deletes like any other hike: the recording screen
        // cannot adopt one without this device's journal.
        guard hike.canBeDeletedFromLibrary(currentHikeID: hikeRecorder.currentHike?.id) else {
            openRecording()
            return
        }

        // Nothing on screen is touched until the store answers: ``HikeDeletion``
        // puts everything back if the save is refused, and the hike is still
        // there. Its id is read first, because the hike is gone afterwards.
        let hikeID = hike.id
        let context = hike.modelContext
        guard case let .committed(deletionPlan) = HikeDeletion.delete(
            hike,
            among: hikes,
            autoSave: autoSave,
            storageIsDurable: appModel.storageIsDurable,
            // The instance that wrote the hike's workout.
            workouts: hikeRecorder.workoutWriter,
            save: Self.deletionSave
        ) else {
            onHikeDeletionRefused()
            return
        }

        // The pop draws the hike's screen once more, off the detached row, which
        // ``Hike/resolveDecodedColumns()`` is what makes safe. After the save is
        // early enough: this method holds the main actor from the delete to
        // here, so no body runs in between.
        appModel.letGo(ofDeletedHike: hikeID, selectedHike: $selectedHike, sheet: presentation, highlight: highlight)
        Task { await hikeRecorder.discardKeptWalk(ofDeletedHike: hikeID) }
        // Stopped now, and at every launch until they are: see
        // ``HikeLinkSharing``.
        if let context, let hikeLinks = appModel.hikeLinks {
            Task { await hikeLinks.stopLinks(ofDeletedHike: hikeID, in: context) }
        }

        if let deletionPlan {
            // Enumerating a route's tile grid is real CPU work, off the main
            // thread.
            Task(priority: .utility) {
                await deletionPlan.removeExclusiveTiles(from: .shared)
            }
        }
    }

    /// *Delete Hike* on the hike's own screen, which has no list of the other
    /// hikes to hand. A read of them that fails deletes nothing: taken for an
    /// empty library, it would free tiles other hikes are drawn from.
    func deleteFromItsScreen(_ hike: Hike) {
        guard let context = hike.modelContext,
              let hikes = try? context.fetch(FetchDescriptor<Hike>())
        else {
            onHikeDeletionRefused()
            return
        }
        delete(hike, among: hikes)
    }

    /// The save *Delete* commits through, which `--ui-test-refuse-hike-deletion`
    /// makes fail.
    static var deletionSave: (ModelContext) throws -> Void {
        #if DEBUG
        if AppLaunchEnvironment.launch.refusesHikeDeletion {
            return { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #endif
        return { try $0.save() }
    }

    func select(_ hike: Hike) {
        clearSearch()
        searchFocused = false
        completer.clear()
        open(hike)
    }

    /// Opens a tapped published hike. The search field keeps its text, unlike for
    /// a tapped hike or place: this is a detour, and backing out of it should
    /// find the query still there.
    func select(_ listing: CommunityListing, importedAs imported: Hike?) {
        searchFocused = false
        presentation.open(listing, importedAs: imported, selectedHike: $selectedHike)
    }

    func select(_ completion: MKLocalSearchCompletion) {
        searchText = completion.title
        searchFocused = false
        completer.commit(query: completion.title)
        startSearch(request: .init(completion: completion), fallbackName: completion.title)
    }

    /// Searches for the raw text, when the hiker hits Return.
    func performSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        appModel.community.titleSearch.search(matching: query)
        searchFocused = false
        // Return ends autocomplete too: the search moves the camera, and its
        // settle would ask a fragment still set again.
        completer.commit(query: query)
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        // The three the suggestions are drawn from: see ``SearchCompleter``.
        request.resultTypes = [.address, .pointOfInterest, .physicalFeature]
        // The suggestions' own bias, or the two halves of one field disagree.
        if let region = completer.region {
            request.region = region
            request.regionPriority = .default
        }
        startSearch(request: request, fallbackName: query)
    }

    /// Cancels the previous request, MapKit's included, before starting another.
    /// The checks below are for a request that finishes after its cancellation
    /// rather than throwing.
    func startSearch(request: MKLocalSearch.Request, fallbackName: String) {
        searchTask?.cancel()
        searchTask = Task {
            let response: MKLocalSearch.Response
            do {
                response = try await MKLocalSearch(request: request).startCancellingWithTask()
            } catch {
                guard !Task.isCancelled else { return }
                onSearchFailed(SearchFailure(underlying: error))
                return
            }
            guard !Task.isCancelled else { return }
            // An empty response still has a `boundingRegion`, which is not a place.
            guard !response.mapItems.isEmpty else {
                onSearchFailed(SearchFailure(reason: .noResults))
                return
            }
            mapController.show(response.boundingRegion)
            // The weather badge moves with the map, to the region's center: a city's
            // region is centered on the city, and its first result need not be.
            appModel.weatherFocus.focus(
                on: .place(
                    response.boundingRegion.center,
                    name: response.mapItems.first?.name ?? fallbackName
                )
            )
            // The detent the map framed the result against.
            presentation.makeRoomForTheMap()
        }
    }

    func presentImporter() {
        showImporter = true
    }

    /// The recording screen, for a library row that is a recording's draft.
    func openRecording() {
        // So its Start is a recording of its own and not the retry of a *Record
        // Instead* that failed.
        hikeRecorder.letGoOfUnclaimedWalk()
        let path = SheetRoute.openRecording(hike: hikeRecorder.currentHike, selectedHike: &selectedHike)
        highlight.move(to: nil)
        presentation.makeRoomForTheMap()
        // The path last: an import can land here from a task. See
        // ``SheetPresentation/path``.
        presentation.path = path
    }

    /// Leaves the maker. The draft is the maker's to keep or throw away.
    func closeTrailDraft() {
        presentation.path.removeAll { $0 == .trailDraft }
    }

    /// Where a drawn trail lands once it is saved, as a saved recording does.
    func showSavedHike(_ hike: Hike) {
        selectedHike = hike
        presentation.makeRoomForTheMap()
        // The path last: a new trail's save finishes on a task, not in a tap.
        presentation.path = [.hike(hike)]
    }

    /// A hike a published preview has just added to the library. Navigated to only
    /// while that preview is in front: the import runs on when the hiker leaves,
    /// and must not replace a newer navigation. The hike is saved either way.
    func openImported(_ hike: Hike, from listing: CommunityListing) {
        guard presentation.isShowingCommunityHike(listing) else { return }
        open(hike)
    }

    func open(_ hike: Hike) {
        selectedHike = hike
        if hike.belongsToActiveRecording(currentHikeID: hikeRecorder.currentHike?.id) {
            openRecording()
        } else {
            presentation.path = [.hike(hike)]
        }
    }
}
