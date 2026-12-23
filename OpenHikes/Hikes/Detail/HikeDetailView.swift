//
//  HikeDetailView.swift
//  OpenHikes
//
//  The screen pushed when a hike is selected: the place card, with the
//  elevation graph at its top, and the walks behind it. It also follows the
//  hiker along the line while it is up.
//

import AsyncAlgorithms
import CoreLocation
import OpenHikesData
import SwiftData
import SwiftUI

struct HikeDetailView: View {
    let hike: Hike
    /// Observed by the map, never read here.
    let highlight: RouteHighlight
    let mapController: MapController
    /// This screen says what it is doing for this hike, and stands it down to
    /// delete what it kept.
    let autoSave: AutoSaveController
    /// Observed, not the process-wide ``MapEntitlement``: the download button
    /// captures an ``ActiveTileSource`` in its action, and one that does not
    /// follow a lapsed subscription would start a bulk download on a paid key.
    let entitlement: MapEntitlementStore
    /// Handed in, not `@AppStorage`: see ``StoredSettings``.
    let settings: StoredSettings
    /// Its ``LocationManager/fixes`` drive the follow loop.
    let locationManager: LocationManager
    /// Fed the same matches as the chart, so the widget keeps up while this
    /// hike is on screen.
    let backgroundTracker: BackgroundTrailTracker
    /// The read of the selected hike's line, which ``ShownLine`` shares while
    /// that is this hike.
    let selectedLine: SelectedLine
    let lineStoreWatch: SelectedLineStoreWatch
    /// `nil` leaves the surface and difficulty sections out. See
    /// ``HikeTrailAnalysis``.
    var trailGraphProvider: (any TrailGraphProviding)?
    /// Handed on to the graph, never read in this body: see
    /// ``ElevationChartShade``.
    var routeShading: RouteShading?
    /// Handed on as a reference, as `tracker` is, and never read in this body.
    let walkSession: TrailWalkSession
    /// See ``PhotoCaptureController``.
    var photoCapture: PhotoCaptureController?
    var photoPins: PhotoMapPinController?
    var placePins: TrailPlacePinController?
    /// `nil` for a launch that must not reach CloudKit: see
    /// ``OpenHikesModel/makeCommunityTransport(retryDeadline:)``.
    var communityTransport: (any CommunityTransporting)?
    /// `nil` for a launch that must not reach the public database: see
    /// ``OpenHikesModel/makeHikeLinkPublisher()``.
    var hikeLinks: HikeLinkSharing?
    /// `nil` for a launch with no watch link: see
    /// ``OpenHikesModel/makeWatchLink(container:recorder:defaults:storageIsDurable:)``.
    var watchLink: WatchSessionCoordinator?
    var onOpenPhoto: (HikePhoto) -> Void = { _ in /* no-op default */ }
    var onOpenPlace: (UUID) -> Void = { _ in /* no-op default */ }
    /// From the *Places* section.
    var onFindPlaces: () -> Void = { /* no-op default */ }
    /// From the history's rows, and from End.
    var onOpenWalk: (HikeWalk) -> Void = { _ in /* no-op default */ }
    /// Collapses the sheet, so the route is in view.
    var onZoomToRoute: () -> Void = { /* no-op default */ }
    var onDelete: (Hike) -> Void = { _ in /* no-op default */ }
    /// Asks for a sent hike's shared copy to be taken down, the delete
    /// question's other answer.
    var onWithdraw: (Hike) -> Void = { _ in /* no-op default */ }
    /// Whether the sheet rests at its smallest detent, which hides
    /// ``segmentPicker``.
    var isSheetCompact = false
    /// Builds what this screen draws from a read of the line. A seam, so
    /// that a suite can hold a build back.
    var prepareContent: @concurrent @Sendable (SelectedLine.Read) async throws(CancellationError)
        -> HikeDetailPreparedContent = HikeDetailPreparation.prepare(reading:)

    private var tileProviderID: String { settings.tileProviderID }
    // Internal for the companion extension files.
    // swiftlint:disable private_swiftui_state
    @Environment(\.modelContext) var modelContext
    @State var downloader = OfflineTileDownloader()
    /// `nil` until measured.
    @State var storedBytes: Int64?
    /// Auto-save's drain notices, coalesced by ``storedBytesRefreshDebounce``.
    /// Each carries the measurement generation it was asked in, so that one
    /// overtaken by another refresh is dropped.
    @State var storedBytesRefreshes = EventFeed<Int>()
    @State var storedBytesMeasurementTask: Task<Void, Never>?
    @State var storedBytesMeasurementGeneration = 0
    /// Which alert is raised: see ``StoredTileDeletion``.
    @State var storageDeletionFailure: StoredTileDeletion.Failure?
    /// This flag and the forms below are presented from inside this screen,
    /// which is inside the sheet's contents: see *The map screen* in
    /// `AGENTS.md`.
    @State var isSharingToCommunity = false
    @State var isWithdrawingFromCommunity = false
    /// Where the photographs would go, non-`nil` while their form is up. The
    /// hike alone does not say: ``CommunityPublishingCheck`` works it out.
    @State var contributionTarget: CommunityPhotoTarget?
    /// The takedown form about the photographs, which names other records than
    /// ``isWithdrawingFromCommunity`` does.
    @State var isWithdrawingPhotosFromCommunity = false
    /// The answer to *Check Whether It's Still Live*, non-`nil` while its
    /// alert is up.
    @State var publicationLiveness: CommunityLivenessAnswer?
    /// Not a case of ``publicationLiveness``: *Reset* is a button of the alert
    /// that state presents, and SwiftUI opens no alert for an answer written
    /// into the state it is dismissing.
    @State var isShowingResetRefusal = false
    // swiftlint:enable private_swiftui_state
    /// Kept by the navigation session, so a change of presentation keeps the
    /// section and an unfinished rename.
    @Bindable var interaction = HikeDetailInteraction()
    /// What everything here that needs the line takes it from. Nothing here
    /// reads `hike.route`: see ``ShownLine``.
    var line: ShownLine { interaction.line }
    private static let storedBytesRefreshDebounce: Duration = .seconds(5)
    private static let compactFadeDuration: TimeInterval = 0.2
    /// Where *Rename* scrolls to.
    private static let headerAnchor = "hike-detail-header"
    private static let sectionSpacing: CGFloat = 24

    /// What was built from the line, and the ``ShownLine/revision`` it was
    /// built at. The figures and the segments are read whatever the revision,
    /// so they stay up while a newer line's are built.
    @State private var prepared: (revision: Int, content: HikeDetailPreparedContent)?
    /// ``prepared`` once it is of the line on screen, so that no graph is
    /// drawn of an older one and no fix matched against it.
    private var current: HikeDetailPreparedContent? {
        prepared.flatMap { $0.revision == line.revision ? $0.content : nil }
    }
    private var profile: RouteProfile? { current?.profile }
    /// The scrubbed and the live position, kept apart so both can be drawn:
    /// see ``TrackerState``.
    @State private var tracker = TrackerState()
    /// Holds auto-follow off `trackerDistance` during a drag.
    @State private var isScrubbing = false
    /// Matcher history, which only event handlers update.
    @State private var follow = FollowState()

    var body: some View {
        // This body reads nothing of `tracker` or `walkSession`, not even
        // through a computed property: both move with every matched fix, which
        // should redraw the chart, the progress card and the controls alone.
        VStack(spacing: 0) {
            segmentPicker
            switch interaction.segment {
            case .details: details
            case .history: history
            }
        }
        // On the container, so *History* keeps the pins on the map.
        .background {
            HikePhotoPinClaim(hike: hike, controller: photoPins, onOpen: onOpenPhoto)
            HikePlacePinClaim(hike: hike, controller: placePins, line: line, onOpen: onOpenPlace)
        }
        .navigationTitle(hike.displayTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // In the bar, which still shows at the smallest detent. This closure
        // is inlined into the body, so the session goes in as a reference.
        .toolbar {
            WalkBar(hike: hike, line: current?.walkableLine, session: walkSession)
        }
        // On the container, so *History* neither restarts the build nor stops
        // the follow loop. Keyed on the line, so an edit made here or on
        // another device starts both again and a rename does not.
        .task(id: line.revision) {
            await prepareLine()
        }
        // An edited line comes with its breakdowns cleared.
        .task(id: line.revision) {
            await loadTrailBreakdowns()
        }
        // At once, not at the next fix, which a hiker standing still never
        // sends.
        .onChange(of: hike.autoFollowEnabled) { _, enabled in
            walkSession.autoFollowDidChange(hikeID: hike.id, enabled: enabled)
            if !enabled {
                tracker.clearLiveMatch()
                // A walk keeps its feeds, as it does when this screen closes.
                // Only a plain follow loses its panel.
                if !walkSession.isWalking(hike.id) {
                    backgroundTracker.endFollowActivity(hikeID: hike.id)
                }
            }
            placeHighlight(autoFollowEnabled: enabled, profile: profile, trackerDistance: tracker.trackerDistance)
            if enabled, let current {
                updateLiveFollow(along: current)
            }
        }
        // Hands the tracker back now: a hiker who has stopped to drag the
        // chart sends no fix that would.
        .onChange(of: isScrubbing) { _, scrubbing in
            guard !scrubbing, let current else { return }
            updateLiveFollow(along: current)
        }
        // The download records its own coverage, because it outlives this
        // screen: see ``OfflineDownloadClaim``. Only the storage row is left
        // to redraw.
        .onChange(of: downloader.phase) { _, phase in
            guard phase != .downloading, downloader.completedRecord != nil else { return }
            refreshStoredBytes()
        }
        .task {
            for await generation in storedBytesRefreshEvents()
                .debounce(for: Self.storedBytesRefreshDebounce) {
                guard generation == storedBytesMeasurementGeneration else { continue }
                refreshStoredBytes()
            }
        }
        .onDisappear {
            invalidateStoredBytesMeasurement()
        }
        // `tracker` goes in as a reference: see
        // ``SwiftUICore/View/trailPhotoCaptureSubject(_:for:profile:tracker:)``.
        .trailPhotoCaptureSubject(photoCapture, for: hike, profile: { profile }, tracker: tracker)
        .offlineStorageAlerts(
            downloader: downloader,
            deletionFailure: $storageDeletionFailure
        )
        // For a hike being walked, not one being read. The read stays inside
        // the closure, or this body gains `walkSession` as an input.
        .keepsScreenAwake { walkSession.isWalking(hike.id) }
    }

    /// Laid out as an Apple Maps place card. A sheet at half height shows only
    /// the top of it, so the graph, the size of the hike and its name come
    /// first, the graph highest because a finger on it moves the pin on the
    /// map above.
    private var details: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                    // First, where a hiker lands after Stop.
                    HikeRouteCheckNotice(hike: hike)
                    // No spacing here: ``HikeProgressCard`` brings its own,
                    // and leaves no gap while it is down.
                    VStack(alignment: .leading, spacing: 0) {
                        elevationSection
                        progressSection(topSpacing: Self.sectionSpacing)
                    }
                    headlineStats
                    header
                        .id(Self.headerAnchor)
                    actionRow
                    photoSection
                    placeSection
                    HikeTrailSection(hike: hike)
                    StatGrid(stats: prepared?.content.figures.grid ?? [])
                    HikeSegmentList(segments: prepared?.content.segments ?? [])
                    mapSection
                    aboutSection
                    closingActions(scroller)
                    HikeDeleteRow(hike: hike, onDelete: onDelete, onWithdraw: onWithdraw)
                }
                .padding()
            }
            .softScrollEdgeEffect(for: .top)
            // See ``SidePanelFit``.
            .fitsSidePanel()
        }
    }

    /// This trail's walks, under the progress card of one that is under way,
    /// which does not scroll away with them.
    private var history: some View {
        VStack(spacing: 0) {
            WhileWalking(hikeID: hike.id, session: walkSession) {
                progressSection().padding([.horizontal, .bottom])
            }
            HikeWalkHistory(hike: hike, onOpen: onOpenWalk)
        }
    }

    /// *History* and not *Walks*, because it holds partial completions too.
    ///
    /// Hidden at the compact detent, where its top would show over the sheet's
    /// edge, and not removed: that would pull the elevation section up into
    /// the same sliver. Untouchable then too, or a tap aimed at the sheet's
    /// chrome switches a section nobody can see.
    private var segmentPicker: some View {
        Picker("Section", selection: $interaction.segment) {
            ForEach(HikeDetailSegment.allCases) { face in
                Text(face.title).tag(face)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("walk-segment")
        .padding(.horizontal)
        .padding(.vertical, 8)
        .opacity(isSheetCompact ? 0 : 1)
        .allowsHitTesting(!isSheetCompact)
        // The flag flips once the drag settles, so without this the picker
        // blinks out after the sheet has stopped.
        .animation(.easeInOut(duration: Self.compactFadeDuration), value: isSheetCompact)
    }
}

// MARK: - HikeDetailView + UI Helpers

private extension HikeDetailView {
    // MARK: Actions

    private var actionRow: some View {
        HikeActionRow(
            hike: hike,
            line: line,
            share: interaction.walkShare,
            placeRows: placePins?.placeRows,
            hikeLinks: hikeLinks,
            watch: watchLink
        ) {
            onZoomToRoute()
            mapController.fitToRoute()
        } offlineTile: {
            if let source = activeTileSource, activeProvider.supportsBulkDownload {
                OfflineDownloadButton(
                    downloader: downloader,
                    canDownload: canDownload
                ) {
                    downloader.start(
                        route: line.current?.route ?? [],
                        source: source,
                        // So a download that was killed resumes: see
                        // ``OfflineTileDownloader/defaultClaimBatchSize``.
                        alreadySaved: OfflineTileDownloader.resumableKeys(
                            from: hike.offlineDownloads,
                            source: source
                        ),
                        claim: offlineDownloadClaim
                    )
                }
            } else if OfflineCountries.areDrawn(on: activeProvider) {
                // The OpenHikes map downloads whole countries.
                HikeOfflineCountryTile(line: line)
            }
        }
    }

    /// See ``HikeMapCard``.
    private var mapSection: some View {
        HikeMapCard(
            hike: hike,
            autoSave: autoSave,
            downloader: downloader,
            settings: settings,
            storedBytes: storedBytes,
            map: offlineMapKind,
            scheduleStoredBytesRefresh: scheduleStoredBytesRefresh,
            deleteStoredTiles: deleteStoredTiles
        )
    }

    private var offlineMapKind: HikeMapCard.MapKind {
        if !mapRendersTiles { return .system(name: activeProvider.name) }
        if activeProvider.supportsBulkDownload || OfflineCountries.areDrawn(on: activeProvider) {
            return .downloadable
        }
        return .browsedOnly
    }

    /// The things done *to* this hike, as a Maps place card closes with them.
    /// Sharing it is in ``actionRow``.
    private func closingActions(_ scroller: ScrollViewProxy) -> some View {
        PlaceCardList {
            communityShareButton
            // A drawn trail is edited here too: see ``TrailDraftSave``.
            if line.pointCount > 1 {
                HikeRouteTrimLink(hike: hike)
            }
            renameButton(scroller)
        }
    }

    private var canDownload: Bool { activeProvider.supportsBulkDownload && line.pointCount > 1 }
    /// `renderable`, not `provider`: a download has to be offered for the
    /// source the map really draws.
    private var activeProvider: TileProvider { .renderable(id: tileProviderID, entitlement: entitlement.state) }

    /// `nil` when the selected map draws no raster tiles, and there is nothing
    /// to fetch.
    private var activeTileSource: ActiveTileSource? { activeProvider.renderedBase.tileSource }

    /// Whether the selected map is fetched as tiles, which is what auto-save
    /// keeps. The hiking routes over it are not: ``HikingRouteSquares`` keeps
    /// their squares.
    private var mapRendersTiles: Bool { !activeProvider.usesSystemBaseMap }

    // MARK: Header

    /// The title is a view of its own and must stay one: a binding made here
    /// would subscribe the whole card to every keystroke. See
    /// ``HikeTitleEditor``.
    private var header: some View {
        PlaceCardHeader {
            HikeTitleEditor(hike: hike, interaction: interaction)
        } subtitle: {
            HikeHeaderSubtitle(
                hike: hike,
                text: HikeDetailFigures.subtitle(prepared?.content.figures, onDay: hike.date)
            )
        }
    }

    /// The field it opens is the title at the top of the card, so the card
    /// scrolls up to it.
    private func renameButton(_ scroller: ScrollViewProxy) -> some View {
        Button {
            interaction.titleDraft = hike.displayTitle
            interaction.isEditingTitle = true
            withAnimation { scroller.scrollTo(Self.headerAnchor, anchor: .top) }
        } label: {
            PlaceCardActionLabel(title: String(localized: "Rename"), systemImage: "pencil")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Rename hike")
    }

    // MARK: Stats

    /// The same three figures, in the same order, as the recording screen's.
    /// The rest stand beside what they describe: see ``HikeDetailFigures``.
    @ViewBuilder private var headlineStats: some View {
        if let headline = prepared?.content.figures.headline, !headline.isEmpty {
            StatStrip {
                ForEach(headline) { stat in
                    StatFigure(stat)
                }
            }
        }
    }

    // MARK: Photos

    /// Always drawn, because it also offers to find photographs.
    private var photoSection: some View {
        HikePhotoSection(
            hike: hike,
            line: line,
            discovery: interaction.photoDiscovery,
            commons: interaction.commonsPhotos,
            settings: settings,
            onOpen: onOpenPhoto
        )
    }

    private var placeSection: some View {
        HikePlaceSection(hike: hike, mapPins: placePins, line: line, onFindPlaces: onFindPlaces, onOpen: onOpenPlace)
    }

    // MARK: Trail data

    /// Asks what this route runs on, and how hard it is, the first time the
    /// hike is opened. Here because ``HikeTrailSection`` is hidden until it
    /// has something to show, and a view that is not up runs no task. Both
    /// breakdowns read one graph.
    ///
    /// A failure is not shown, since nobody asked for this. The next open
    /// tries again.
    private func loadTrailBreakdowns() async {
        guard let trailGraphProvider, hike.needsTrailBreakdowns else { return }
        let read = line.show(hike, selection: selectedLine, followedBy: lineStoreWatch)
        let breakdowns = await HikeTrailAnalysis.breakdowns(
            route: await read.route,
            provider: trailGraphProvider
        )
        // Nor for a line replaced while it was measured: the answer is stored
        // on the hike, where the new line's own task would find it and measure
        // nothing. See ``SelectedLine/refresh()``.
        guard !Task.isCancelled, !read.isReplaced, !breakdowns.isEmpty else { return }
        withAnimation {
            if let surface = breakdowns.surface {
                hike.surfaceBreakdown = surface
            }
            if let difficulty = breakdowns.difficulty {
                hike.difficultyBreakdown = difficulty
            }
        }
    }

    // MARK: Metadata

    /// GPX metadata, the credit of a community import, and how the line was
    /// made.
    ///
    /// *Shared by* is a row of its own, and not a fallback into *Author*: one
    /// is somebody who published a walk here, the other whatever a file said.
    @ViewBuilder private var aboutSection: some View {
        let made = prepared?.content.figures.about ?? []
        if hasMetadata || !made.isEmpty {
            PlaceCardList(title: String(localized: "About")) {
                if let description = hike.trackDescription { aboutRow("Description", description) }
                if let author = hike.author { aboutRow("Author", author) }
                if let sharedBy = hike.importedAuthorName { aboutRow("Shared by", sharedBy) }
                if let keywords = hike.keywords { aboutRow("Keywords", keywords) }
                ForEach(made) { stat in
                    StatRow(stat)
                }
            }
        }
    }

    private var hasMetadata: Bool {
        hike.trackDescription != nil
            || hike.author != nil
            || hike.importedAuthorName != nil
            || hike.keywords != nil
    }

    private func aboutRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        DetailRow(label: label, value: value)
            .padding(.vertical, 10)
    }

    // MARK: Elevation

    @ViewBuilder private var elevationSection: some View {
        switch ElevationGraph(profile) {
        case let .profile(profile, _):
            // `tracker` is passed on, never read here.
            HikeElevationChart(
                hike: hike,
                profile: profile,
                tracker: tracker,
                shading: routeShading,
                onScrub: { distance in
                    tracker.trackerDistance = distance
                    highlight.move(to: profile.coordinate(atDistance: distance))
                },
                onScrubbingChanged: { scrubbing in
                    isScrubbing = scrubbing
                    // With Follow on, the pin is hidden once the finger lifts,
                    // or it would stand at the scrubbed place against the live
                    // location.
                    if !scrubbing, hike.autoFollowEnabled {
                        highlight.move(to: nil)
                    }
                }
            )
        case .pending:
            ElevationChartRoom()
        case .absent:
            HikeElevationPlaceholder(hike: hike, line: line)
        }
    }

    // MARK: Progress

    /// The walk under way and how far along the trail it is: see
    /// ``HikeProgressCard``. Handed `tracker` and the session as references
    /// this body never reads.
    @ViewBuilder
    private func progressSection(topSpacing: CGFloat = 0) -> some View {
        if let profile, profile.totalDistanceMeters > 0 {
            HikeProgressCard(
                hike: hike,
                profile: profile,
                tracker: tracker,
                session: walkSession,
                topSpacing: topSpacing,
                onOpenWalk: onOpenWalk
            )
        }
    }

    // MARK: The line

    /// Builds what the screen draws from the line, then follows the hiker
    /// along it: the work a new line restarts.
    private func prepareLine() async {
        let read = line.show(hike, selection: selectedLine, followedBy: lineStoreWatch)
        let revision = line.revision
        let content: HikeDetailPreparedContent
        do throws(CancellationError) {
            content = try await prepareContent(read)
        } catch {
            return
        }
        // A newer line can land just before it cancels this run, and what was
        // built here is then of an older one.
        guard !Task.isCancelled, revision == line.revision else { return }
        // With what was built from it, so the card is drawn once for both.
        line.land(content.line, from: read)
        prepared = (revision, content)
        tracker.trackerDistance = 0
        tracker.clearLiveMatch()
        follow.anchor = nil
        follow.search = OffRouteSearchPolicy()
        // Through the Follow switch's own policy, because with Follow on a pin
        // at the trailhead reads as the hiker's position. A line with no
        // points, after a first read that failed, has no place for a pin, and
        // the policy would leave the last hike's up.
        if content.profile.coordinate(atDistance: 0) == nil {
            highlight.move(to: nil)
        } else {
            placeHighlight(autoFollowEnabled: hike.autoFollowEnabled, profile: content.profile, trackerDistance: 0)
        }
        refreshStoredBytes(along: content.line.route)
        // Only while this is still the selected hike: an import or a recording
        // can take the selection with this screen up, and announcing this one
        // would point auto-save, and the map's read of the line, at the wrong
        // hike.
        if lineStoreWatch.follows(hike) {
            autoSave.reannounceSelection(hike)
        }
        // The hiker may be standing still, with no fix to notice the edit by,
        // and a walk along the old line must not be shown on the new one.
        walkSession.endIfRouteChanged(knowing: (hike.id, content.walkRevision))
        // Or the first live fix races the widget's first snapshot of this
        // trail.
        await backgroundTracker.waitForSelectionPublish()
        await followLocation()
    }

    // MARK: Auto-follow

    /// Matches each published fix against the route while following is on or
    /// this hike is being walked. Only following moves the chart's tracker.
    ///
    /// Driven by ``LocationManager/fixes`` and not by a timer, so it costs
    /// nothing while the hiker stands still. What cannot wait for a fix is in
    /// `body`'s `onChange` handlers. Asks for ``current`` on every fix,
    /// because one can arrive between a newer line and the cancellation it
    /// brings.
    private func followLocation() async {
        await backgroundTracker.whileScreenFollows(hike.id, isMatching: { matchesFixes }, {
            for await _ in locationManager.fixes {
                if let current { updateLiveFollow(along: current) }
            }
        })
    }

    private var matchesFixes: Bool {
        hike.autoFollowEnabled || walkSession.isWalking(hike.id)
    }

    /// Puts the map pin where ``FollowInteractionPolicy`` says.
    private func placeHighlight(autoFollowEnabled: Bool, profile: RouteProfile?, trackerDistance: Double) {
        switch FollowInteractionPolicy.highlightUpdate(
            autoFollowEnabled: autoFollowEnabled,
            isScrubbing: isScrubbing,
            profile: profile,
            trackerDistance: trackerDistance
        ) {
        case .unchanged: break
        case .clear: highlight.move(to: nil)
        case .move(let coordinate): highlight.move(to: coordinate)
        }
    }

    /// Clears the live dot, and tells the widget's feed what became of the
    /// fix.
    ///
    /// - Parameter offRoute: the match of a fix too far from the line to
    ///   count. How far off it fell is what ``OffTrailWatch`` waits for. `nil`
    ///   for a fix too inaccurate to match, which says nothing about where the
    ///   hiker is.
    private func clearLiveFollow(
        along content: HikeDetailPreparedContent,
        offRoute: (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)? = nil
    ) {
        tracker.clearLiveMatch()
        // A walk reports losing the route even with Follow off. A paused one
        // does not: the widget says Paused, and that stands.
        if matchesFixes, walkSession.publishes(hikeID: hike.id) {
            backgroundTracker.publishLiveFix(
                hike: hike,
                profile: content.profile,
                match: offRoute,
                line: content.line,
                walk: walkSession.payload(for: hike.id)
            )
        }
    }

    /// Matches the latest fix, and hands the walk and the widget the line
    /// `content` was built from, so that neither reads it from the hike.
    private func updateLiveFollow(along content: HikeDetailPreparedContent) {
        // A fix too inaccurate to match leaves `follow.search` alone: it must
        // neither re-arm the whole-route search nor spend one of the fixes
        // that delay it.
        //
        // An abandoned walk is ended first, or this fix would extend it.
        walkSession.endIfAbandoned()
        let fix: RouteFix?
        if matchesFixes {
            fix = locationManager.routeFix(
                maximumHorizontalAccuracy: RouteProfile.followMatchThresholdMeters
            )
        } else {
            fix = nil
        }
        let searchScope = follow.search.scope
        let match = FollowAnchor.advance(
            &follow.anchor,
            on: content.profile,
            to: fix,
            scope: searchScope
        )
        guard let fix else {
            clearLiveFollow(along: content)
            return
        }
        let onRoute = (match?.offRouteMeters ?? .greatestFiniteMagnitude)
            <= RouteProfile.followMatchThresholdMeters
        follow.search.record(matched: onRoute, scope: searchScope)
        guard onRoute, let match else {
            // Being off the route is what lets a new walk start here after an
            // End.
            walkSession.recordOffRoute(hikeID: hike.id)
            clearLiveFollow(along: content, offRoute: match)
            return
        }
        // The first match proposes a walk, and later ones start it and extend
        // it. Selecting a hike starts nothing.
        let completedWalk = walkSession.recordForegroundMatch(
            hike: hike,
            profile: content.profile,
            distance: match.distanceAlongRoute,
            accuracy: fix.horizontalAccuracy,
            revision: content.walkRevision,
            at: fix.timestamp
        )
        if hike.autoFollowEnabled {
            updateLiveTracker(distance: match.distanceAlongRoute, coordinate: match.coordinate)
        }
        // Asked after the match, because the fix that completed a walk leaves
        // no record, and publishing it would put a plain follow over the
        // finished panel the end has queued.
        guard !completedWalk, walkSession.publishes(hikeID: hike.id) else { return }
        backgroundTracker.publishLiveFix(
            hike: hike,
            profile: content.profile,
            match: match,
            line: content.line,
            walk: walkSession.payload(for: hike.id)
        )
    }

    /// Moves only what this screen draws.
    ///
    /// - Parameter coordinate: where the match fell, which a photo or a place
    ///   added now is pinned to: see ``TrackerState/liveMatch``.
    private func updateLiveTracker(distance: Double, coordinate: CLLocationCoordinate2D) {
        tracker.showLiveMatch(at: distance, on: coordinate)
        // A scrub keeps the tracker under the finger.
        guard !isScrubbing else { return }
        // The guard ``TrackerState/showLiveMatch(at:on:)`` keeps, for its
        // reason.
        if tracker.trackerDistance != distance {
            tracker.trackerDistance = distance
        }
        // The location puck shows where the hiker is, so the pin is up only
        // during a scrub.
        highlight.move(to: nil)
    }

}
