//
//  HikeDetailView.swift
//  OpenHikes
//
//  Pushed when a hike is selected. Surfaces every stat we can derive from the
//  GPX file, with an interactive elevation graph at the top.
//

import AsyncAlgorithms
import CoreLocation
import OpenHikesData
import SwiftData
import SwiftUI

struct HikeDetailView: View {
    let hike: Hike
    /// Reference type the map observes directly — writing to it doesn't re-render this view.
    let highlight: RouteHighlight
    /// Drives one-shot map commands (the Zoom button).
    let mapController: MapController
    /// Keeps the tiles browsed around the selected hike, where the hiker has
    /// asked for that in Settings. This screen says whether it is, and stands
    /// it down to delete what it kept.
    let autoSave: AutoSaveController
    /// The Pro unlock, observed rather than read from the process-wide
    /// ``MapEntitlement``. The offline controls below resolve a provider *and*
    /// capture its ``ActiveTileSource`` into the download button's action, so a
    /// snapshot that cannot invalidate this body is a snapshot that lets a
    /// lapsed subscription start a bulk download against a paid key.
    let entitlement: MapEntitlementStore
    /// The map the hiker chose, which decides what this screen offers to
    /// save. Handed in rather than held as
    /// `@AppStorage` — see ``StoredSettings``.
    let settings: StoredSettings
    /// Source of the user's live location. Auto-follow consumes
    /// ``LocationManager/fixes``, so it is driven per published fix, not by a timer.
    let locationManager: LocationManager
    /// Fed the same auto-follow matches as the chart/map, throttled, so the
    /// widget stays reasonably fresh while this hike is being viewed.
    let backgroundTracker: BackgroundTrailTracker
    /// Where the selected hike's line is read, and what follows it in the
    /// store. This screen reads its hike's line from the same read while
    /// that hike is the selected one — see ``ShownLine``.
    let selectedLine: SelectedLine
    let lineStoreWatch: SelectedLineStoreWatch
    /// OSM walking graph behind the surface and difficulty sections. `nil`
    /// disables both — see ``HikeTrailAnalysis``.
    var trailGraphProvider: (any TrailGraphProviding)?
    /// What the map colours the selected hike's line by, which the graph is
    /// then drawn in. Handed on to the graph, and never read from this body
    /// — see ``ElevationChartShade``.
    var routeShading: RouteShading?
    /// The walk under way, fed each on-route match from the follow loop
    /// below. Passed to the progress row and the controls as a reference the
    /// way `tracker` is, and never read from this body — see
    /// ``TrailWalkSession``.
    let walkSession: TrailWalkSession
    /// Offers the map's camera pill while this screen is up, and tells it
    /// where on the trail a photo taken now belongs. See
    /// ``PhotoCaptureController``.
    var photoCapture: PhotoCaptureController?
    /// Draws this hike's anchored photos on the map while this screen is up.
    /// See ``PhotoMapPinController``.
    var photoPins: PhotoMapPinController?
    /// Draws this hike's marked places on the map while this screen is up.
    /// See ``TrailPlacePinController``.
    var placePins: TrailPlacePinController?
    /// How this hike is offered to the community, or `nil` for a launch that
    /// must not reach CloudKit — see
    /// ``OpenHikesModel/makeCommunityTransport(retryDeadline:)``. Taken as a dependency
    /// rather than read from the environment, like everything else this screen
    /// needs, so a preview or a suite decides it outright.
    var communityTransport: (any CommunityTransporting)?
    /// Where *Share Link* makes and stops a hike's links, or `nil` for a
    /// launch that must not reach the public database — see
    /// ``OpenHikesModel/makeHikeLinkPublisher()``. A dependency for the
    /// reason ``communityTransport`` is one.
    var hikeLinks: HikeLinkSharing?
    /// Where *Send to Apple Watch* sends this hike's trail, or `nil` for a
    /// launch with no watch link — see
    /// ``OpenHikesModel/makeWatchLink(container:recorder:defaults:storageIsDurable:)``. A
    /// dependency for the reason ``communityTransport`` is one.
    var watchLink: WatchSessionCoordinator?
    /// Pushes the full-space viewer for a tapped thumbnail.
    var onOpenPhoto: (HikePhoto) -> Void = { _ in /* no-op default */ }
    /// Pushes one of this hike's places. See ``HikePlaceView``.
    var onOpenPlace: (UUID) -> Void = { _ in /* no-op default */ }
    /// Opens *Places Around Trail*, from the *Places* section.
    var onFindPlaces: () -> Void = { /* no-op default */ }
    /// Pushes a finished walk's summary — from the History segment's rows,
    /// and from End.
    var onOpenWalk: (HikeWalk) -> Void = { _ in /* no-op default */ }
    /// Collapses the sheet so the map is visible when zooming to the route.
    var onZoomToRoute: () -> Void = { /* no-op default */ }
    /// Deletes the hike, from the row at the foot of this screen — see
    /// ``HikeDeleteRow``. The list's swipe deletes through the same.
    var onDelete: (Hike) -> Void = { _ in /* no-op default */ }
    /// Asks for a sent hike's shared copy to be taken down, the delete
    /// question's other answer.
    var onWithdraw: (Hike) -> Void = { _ in /* no-op default */ }
    /// Whether the sheet this screen is pushed into is resting at its smallest
    /// detent, where only the search field's worth of height is on screen.
    ///
    /// The one thing of this screen's that reaches down there is the section
    /// picker — see ``segmentPicker`` for what it does about it. A plain
    /// `Bool` rather than the presentation itself, and no new cost: the sheet's
    /// own body already reads ``SheetPresentation/isCompact`` for its hikes
    /// list, so this screen is rebuilt on that transition either way.
    var isSheetCompact = false

    /// The active tile source, mirrored from *Map Modes* so offline downloads use the
    /// same provider (and API key) the map is currently drawing.
    private var tileProviderID: String { settings.tileProviderID }
    // Shared with the offline-storage and community helpers in the
    // companion extension files.
    // swiftlint:disable private_swiftui_state
    @Environment(\.modelContext) var modelContext
    @State var downloader = OfflineTileDownloader()
    /// Disk space used by this hike's saved tiles; `nil` until measured.
    @State var storedBytes: Int64?
    /// Auto-save drain notifications, coalesced by ``storedBytesRefreshDebounce``.
    /// Each carries the measurement generation current when it was requested,
    /// which is what lets a refresh that has already happened for another
    /// reason retire the trailing one instead of paying for it twice.
    @State var storedBytesRefreshes = EventFeed<Int>()
    @State var storedBytesMeasurementTask: Task<Void, Never>?
    @State var storedBytesMeasurementGeneration = 0
    /// Why the last attempt to delete this hike's offline tiles did not
    /// happen, and so which alert is raised — see ``StoredTileDeletion``.
    @State var storageDeletionFailure: StoredTileDeletion.Failure?
    /// Whether the community share form is up. Presented from inside this
    /// screen, which is inside the persistent sheet's *contents* — see the
    /// repository instructions on why a `.sheet` beside that presentation is
    /// never presented at all.
    @State var isSharingToCommunity = false
    /// Whether the takedown-request form is up. Here for the reason
    /// ``isSharingToCommunity`` is, and presented from the same place.
    @State var isWithdrawingFromCommunity = false
    /// The hike a photo contribution would be attached to, non-`nil` while
    /// that form is up.
    ///
    /// The target rather than a `Bool`, because unlike the two above this
    /// sheet cannot be built from the hike alone: where the photographs go is
    /// worked out by ``CommunityPublishingCheck`` and is the one thing the
    /// form has to be handed. Presented from the same place as the other two
    /// and for the same reason.
    @State var contributionTarget: CommunityPhotoTarget?
    /// Whether the takedown-request form is up *about the photographs*. A
    /// second flag rather than a second case of ``isWithdrawingFromCommunity``
    /// because the two name different records and a hike can be in only one of
    /// the two conversations — a flag that had to say which would be a third
    /// thing to keep in step with the two columns that already decide it.
    @State var isWithdrawingPhotosFromCommunity = false
    /// What the hiker's *is this still live?* tap came back with, non-`nil`
    /// while the alert reporting it is up.
    ///
    /// An answer rather than a `Bool` because all three outcomes have to be
    /// said out loud — still live, taken down, and could not ask — and only
    /// one of them offers an action. See
    /// ``CommunityPublicationCheck/Liveness``, which this adds the failure to
    /// for the reason the check itself throws rather than swallowing.
    @State var publicationLiveness: CommunityLivenessAnswer?
    /// Whether the alert saying *Reset* was refused is up.
    ///
    /// Its own flag rather than a case of ``publicationLiveness``: *Reset* is a
    /// button of the alert that state presents, and an answer written back into
    /// the state that alert is dismissing is one SwiftUI never opens an alert
    /// for. The trail maker's Save and its refusal are two presentations for
    /// the same reason.
    @State var isShowingResetRefusal = false
    // swiftlint:enable private_swiftui_state
    /// Owned by the navigation session so changing presentation hosts keeps
    /// the selected section and an unfinished rename. Read only by this screen.
    @Bindable var interaction = HikeDetailInteraction()
    /// The hike's line, read off the main actor and read again only when it
    /// changes, which is what everything on this screen that needs the line
    /// takes it from. Nothing here reads `hike.route`: after any save to the
    /// store, that decoded the whole line on the main actor again (#1252).
    /// See ``ShownLine``.
    var line: ShownLine { interaction.line }
    private static let storedBytesRefreshDebounce: Duration = .seconds(5)
    /// How long the section picker takes to fade as the sheet settles at,
    /// or leaves, its smallest detent. See ``segmentPicker``.
    private static let compactFadeDuration: TimeInterval = 0.2
    /// Where *Rename* scrolls to, so the field it opens is on screen.
    private static let headerAnchor = "hike-detail-header"
    /// The clear space between two sections of the card.
    private static let sectionSpacing: CGFloat = 24

    /// Built once per line in `.task`, never in `init`. Scrubbing then resolves
    /// points in O(log n).
    @State private var profile: RouteProfile?
    /// The hike's figures, computed once per line with the route profile off
    /// the main actor so navigation does not pay the route-sized work, each
    /// under its own name so every section takes its own — see
    /// ``HikeDetailFigures``.
    @State private var figures: HikeDetailFigures?
    /// The segments the line's pauses cut it into, built with ``figures``.
    @State private var segments: [RouteSegment] = []
    /// The line ``profile`` and ``figures`` were built from, so a restart
    /// of the preparation task can tell a new line from the same one again,
    /// and so the follow loop can hand the line on with each fix.
    @State private var preparedLine: PreparedLine?
    /// Tracker/live-follow positions, isolated in a reference type — see
    /// ``TrackerState``. Drawn on the chart as two separate markers so a manual
    /// scrub and the live position can both be visible at once.
    @State private var tracker = TrackerState()
    /// True while a finger is actively dragging the elevation chart — pauses
    /// auto-follow's own updates to `trackerDistance` so it doesn't fight the drag.
    @State private var isScrubbing = false
    /// Matcher history is updated only by event handlers, independently of
    /// the chart's manual tracker and of this screen's render state.
    @State private var follow = FollowState()

    var body: some View {
        // Auto-follow's per-fix tracker updates must NOT re-run this body —
        // they live in `tracker` (a `TrackerState`), which this body never
        // reads, so those updates invalidate only the chart and the progress
        // row below. If it starts re-running at that cadence again, something
        // re-introduced a read of `tracker`'s properties into this body
        // (directly or via a computed var it calls, like `elevationSection`).
        // The same goes for `walkSession`: a matched fix that extends a walk
        // redraws the progress row and the controls, and nothing above them.
        VStack(spacing: 0) {
            segmentPicker
            switch interaction.segment {
            case .details: details
            case .history: history
            }
        }
        // On the container rather than in the Photos and Places sections, so
        // flipping to History leaves the photos and places on the map — see
        // ``HikePhotoPinClaim`` and ``HikePlacePinClaim``.
        .background {
            HikePhotoPinClaim(hike: hike, controller: photoPins, onOpen: onOpenPhoto)
            HikePlacePinClaim(hike: hike, controller: placePins, line: line, onOpen: onOpenPlace)
        }
        .navigationTitle(hike.displayTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // Start, then Pause or Resume and End, in the bar, which is still
        // showing at the sheet's smallest detent, with the walk's phase and
        // clock in the title's place while it is under way — see
        // ``WalkToggleButton``, ``WalkEndButton`` and ``WalkBarTitle``.
        // Handed the session as a reference, like ``WalkControls`` below:
        // this closure is inlined into the body, and none dereferences it.
        .toolbar {
            WalkBar(hike: hike, profile: profile, walkRevision: preparedLine?.walkRevision, session: walkSession)
        }
        // On the container rather than on the Details face, so flipping to
        // History neither restarts the profile build nor stops the follow
        // loop: a walk keeps accruing while its hiker reads its history.
        //
        // Keyed on the line rather than the id — see ``ShownLine`` — so an
        // edit that arrives while this screen is up, made here or on another
        // device, cancels the old build and the old follow loop and starts
        // both again on the new one. A rename, a tint or any other save moves
        // nothing this reads.
        .task(id: line.revision) {
            await prepareLine()
        }
        // An edited line comes with its breakdowns cleared, so the same key
        // that rebuilds the profile asks again for the new one.
        .task(id: line.revision) {
            await loadTrailBreakdowns()
        }
        // Toggling off should clear the live dot immediately, not wait for the
        // next fix. Toggling on should hand the map pin back to auto-follow
        // right away, rather than leaving a stale manual pin up until the
        // hiker's next step publishes one.
        .onChange(of: hike.autoFollowEnabled) { _, enabled in
            walkSession.autoFollowDidChange(hikeID: hike.id, enabled: enabled)
            if !enabled {
                tracker.clearLiveMatch()
                // A walk keeps its phase and its feeds, just as it does when
                // this screen closes. Only a plain follow loses its panel.
                if !walkSession.isWalking(hike.id) {
                    backgroundTracker.endFollowActivity(hikeID: hike.id)
                }
            }
            placeHighlight(autoFollowEnabled: enabled, profile: profile, trackerDistance: tracker.trackerDistance)
            if enabled, let profile, let preparedLine {
                updateLiveFollow(profile: profile, along: preparedLine)
            }
        }
        // A scrub ends with the persistent tracker parked under the finger,
        // and auto-follow used to take it back on its next tick. Now that it
        // only wakes on a published fix, hand it back here — someone who has
        // stopped to drag the chart is, by definition, not producing new
        // fixes, so waiting for one could park the tracker there indefinitely.
        .onChange(of: isScrubbing) { _, scrubbing in
            guard !scrubbing, let profile, let preparedLine else { return }
            updateLiveFollow(profile: profile, along: preparedLine)
        }
        // A download records and commits its own coverage now — see
        // ``OfflineDownloadClaim`` — because this screen is gone the moment
        // the hiker taps back and the run carries on writing tiles either
        // way. What is left here is redrawing the storage row for a screen
        // that is still up, against a manifest already on disk.
        .onChange(of: downloader.phase) { _, phase in
            guard phase != .downloading, downloader.completedRecord != nil else { return }
            refreshStoredBytes()
        }
        .task {
            // A trailing measurement, once the auto-save drain settles. The
            // task's own lifetime retires it when the view goes away, so
            // there's no timer to cancel by hand.
            for await generation in storedBytesRefreshEvents()
                .debounce(for: Self.storedBytesRefreshDebounce) {
                guard generation == storedBytesMeasurementGeneration else { continue }
                refreshStoredBytes()
            }
        }
        .onDisappear {
            invalidateStoredBytesMeasurement()
        }
        // Offers the map's camera pill while this screen is up, and tells it
        // where a photo — or a place — added now belongs on this trail. See
        // ``SwiftUICore/View/trailPhotoCaptureSubject(_:for:profile:tracker:)``
        // for why `tracker` goes in as a reference.
        .trailPhotoCaptureSubject(photoCapture, for: hike, profile: { profile }, tracker: tracker)
        .offlineStorageAlerts(
            downloader: downloader,
            deletionFailure: $storageDeletionFailure
        )
        // A hike being *walked* is the other half of what the switch is for.
        // Merely reading a trail's detail holds nothing, which is why the
        // question is the walk session's rather than this screen's presence.
        // The read is deliberately inside the closure: this body must not gain
        // `walkSession` as an input — see the note at the top of `body`.
        .keepsScreenAwake { walkSession.isWalking(hike.id) }
    }

    /// Everything derived from the file, laid out as an Apple Maps place card
    /// under the elevation chart.
    ///
    /// **What a sheet at half height shows is the top of this**: the graph,
    /// the figures that say how big the hike is, and its name and day. So
    /// the three stand first and in that order, the graph on top because a
    /// finger on it moves the pin on the map above the sheet. Then what is
    /// done with the hike, what it looks like and passes, what the ground is
    /// like, the rest of its figures, how it sits on the map and what it is,
    /// and last the things done *to* it.
    private var details: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                    // First, where a hiker who has just pressed Stop lands:
                    // it is there only while the line asks for a look.
                    HikeRouteCheckNotice(hike: hike)
                    // No spacing of this stack's own: the card under the
                    // graph brings its own while it is up, and leaves no gap
                    // while it is not — see ``HikeProgressCard``.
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
                    StatGrid(stats: figures?.grid ?? [])
                    HikeSegmentList(segments: segments)
                    mapSection
                    aboutSection
                    closingActions(scroller)
                    HikeDeleteRow(hike: hike, onDelete: onDelete, onWithdraw: onWithdraw)
                }
                .padding()
            }
            // The elevation chart and the tinted header run right up under the
            // navigation bar. `.soft` is the progressive blur that lets them
            // scroll away behind it instead of meeting a hard line, which is
            // what the bar's own glass is drawn to sit on.
            .softScrollEdgeEffect(for: .top)
            // What the side panel stands as tall as — see ``SidePanelFit``.
            .fitsSidePanel()
        }
    }

    /// This trail's walks — and, while one is under way, the same progress
    /// card Details draws, above them. A walk in progress is the one thing
    /// on this screen a hiker must not have to hunt for, and History is where
    /// they land after flipping over to see how their last walk compared.
    /// Not scrolled with the list: it is the walk now, and the rows are walks
    /// before.
    private var history: some View {
        VStack(spacing: 0) {
            WhileWalking(hikeID: hike.id, session: walkSession) {
                progressSection().padding([.horizontal, .bottom])
            }
            HikeWalkHistory(hike: hike, onOpen: onOpenWalk)
        }
    }

    /// `Details | History`. *History* rather than *Walks* because it holds
    /// partial completions as well as full ones. Above the scroll view rather
    /// than inside it, so it stays put while either face scrolls.
    ///
    /// **Hidden, not removed, at the compact detent.** Eighty points of sheet
    /// is a navigation bar and about twenty points more, and those twenty are
    /// exactly where this sits — so a sheet dragged down to peek at the map
    /// kept the top of the segmented control poking out over it. Taking the
    /// picker out of the stack instead would pull the scroll view up by its
    /// height and put the top of the elevation section in that same sliver:
    /// the same leak, with a different thing leaking. It would also change the
    /// spacing the other detents are read at, which is the one thing this must
    /// not touch.
    ///
    /// `allowsHitTesting` along with the opacity, because the sliver is
    /// tappable: without it, a tap aimed at the sheet's chrome down there
    /// switches a section the hiker cannot see.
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
        // The flag flips when the drag settles rather than as it moves, so
        // without this the picker blinks out a frame after the sheet stops.
        .animation(.easeInOut(duration: Self.compactFadeDuration), value: isSheetCompact)
    }
}

// MARK: - HikeDetailView + UI Helpers

private extension HikeDetailView {
    // MARK: Actions

    /// Zoom, Follow, Offline and Share, under the title — see
    /// ``HikeActionRow``.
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
                        // What a previous run already put on disk and
                        // claimed, so a download killed at 90% resumes
                        // rather than starting over — see
                        // ``OfflineTileDownloader/defaultClaimBatchSize``.
                        alreadySaved: OfflineTileDownloader.resumableKeys(
                            from: hike.offlineDownloads,
                            source: source
                        ),
                        claim: offlineDownloadClaim
                    )
                }
            } else if OfflineCountries.areDrawn(on: activeProvider) {
                // The OpenHikes map downloads whole countries — see
                // ``HikeOfflineCountryTile``.
                HikeOfflineCountryTile(line: line)
            }
        }
    }

    /// How this hike sits on the map: the way to the screen that restyles
    /// its line, what of the map is saved for it, and the way to delete that
    /// — see ``HikeMapCard``.
    ///
    /// The card held an *Auto-Save Tiles* switch for every hike while
    /// browsing was the only way the default map could be kept. It is one
    /// switch on Settings' storage page now (``AutoSaveTilesSection``), and the
    /// card says here what it is doing for this hike.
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

    /// What the selected map offers this hike for use with no signal, which
    /// is what the note in the card is about.
    private var offlineMapKind: HikeMapCard.MapKind {
        if !mapRendersTiles { return .system(name: activeProvider.name) }
        if activeProvider.supportsBulkDownload || OfflineCountries.areDrawn(on: activeProvider) {
            return .downloadable
        }
        return .browsedOnly
    }

    /// The list a Maps place card closes with: the things done *to* this hike
    /// rather than with it on the trail. Each row is its own control for the
    /// reason each was a glyph of its own before — they share nothing but the
    /// list.
    ///
    /// Sharing the hike with its photographs is not one of them any more: it
    /// is the second choice under *Share*, beside the file it is the other
    /// form of — see ``HikeActionRow``.
    private func closingActions(_ scroller: ScrollViewProxy) -> some View {
        PlaceCardList {
            communityShareButton
            // Every line is edited where it lies, whichever way it arrived:
            // a trail drawn in the maker keeps nothing to reopen there — see
            // ``TrailDraftSave``.
            if line.pointCount > 1 {
                HikeRouteTrimLink(hike: hike)
            }
            renameButton(scroller)
        }
    }

    private var canDownload: Bool { activeProvider.supportsBulkDownload && line.pointCount > 1 }
    /// `renderable`, not `provider`: this drives whether a bulk download is
    /// offered at all, so it has to name the source the map is really drawing.
    private var activeProvider: TileProvider { .renderable(id: tileProviderID, entitlement: entitlement.state) }

    /// `nil` when the selected map draws no raster tiles, which is also when
    /// there is nothing a download could fetch.
    private var activeTileSource: ActiveTileSource? { activeProvider.renderedBase.tileSource }

    /// Whether the selected map is fetched as tiles, which is what auto-save
    /// keeps. The hiking-route layer over it is not: it is drawn from squares
    /// the layer keeps for itself (``HikingRouteSquares``), so over Apple's
    /// map it leaves nothing to save — the answer
    /// `OpenHikesModel.makeAutoSaveController` gives the controller.
    private var mapRendersTiles: Bool { !activeProvider.usesSystemBaseMap }

    // MARK: Header

    /// The place-card title row: the hike's name, and under it the hike's
    /// colour, what kind of line it is and its day — with the hours it ran
    /// between, once the line has been read and has a clock
    /// (``HikeDetailFigures/subtitle(_:onDay:)``). They were the *Start* and
    /// *End* rows that closed the statistics.
    ///
    /// No mark beside the name, as a Maps place card has none: it was the
    /// hiking figure every hike had, and took a line of a long name's width.
    ///
    /// The title is a view of its own, and must stay one: this is built inside
    /// the card's `ScrollViewReader`, and the rename field's binding made here
    /// would subscribe the whole card to every keystroke — see
    /// ``HikeTitleEditor``.
    private var header: some View {
        PlaceCardHeader {
            HikeTitleEditor(hike: hike, interaction: interaction)
        } subtitle: {
            HikeHeaderSubtitle(hike: hike, text: HikeDetailFigures.subtitle(figures, onDay: hike.date))
        }
    }

    /// *Rename* in the closing list. The field it opens is the title itself,
    /// at the top of the card, so the list scrolls up to it rather than
    /// leaving the hiker typing into something off screen.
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

    /// The figures that answer "how big is it", in the strip under the
    /// graph — the same three, in the same order, as the recording screen's.
    /// The rest are each drawn beside what they describe: see
    /// ``HikeDetailFigures``.
    @ViewBuilder private var headlineStats: some View {
        if let headline = figures?.headline, !headline.isEmpty {
            StatStrip {
                ForEach(headline) { stat in
                    StatFigure(stat)
                }
            }
        }
    }

    // MARK: Photos

    /// Always drawn, on every hike: the strip when there are photos, and the
    /// offer to go and find some either way. See ``HikePhotoSection``.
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

    /// The places marked along this trail, and the pins that draw them.
    ///
    /// Its own view for the reason every other section here is one — see
    /// ``HikePlaceSection``.
    private var placeSection: some View {
        HikePlaceSection(hike: hike, mapPins: placePins, line: line, onFindPlaces: onFindPlaces, onOpen: onOpenPlace)
    }

    // MARK: Trail data

    /// Asks OpenStreetMap what this route runs on, and how hard it is, the
    /// first time the hike is opened.
    ///
    /// It runs here rather than inside ``HikeTrailSection`` because that is
    /// hidden until it has something to show, and a view that isn't in the
    /// hierarchy can't run the task that would put it there. Doing it once for
    /// both breakdowns is also the cheaper arrangement: they read different
    /// tags off the same ways, so they share one fetch, one decode and one
    /// walk over the graph.
    ///
    /// Failure is deliberately invisible. Nobody asked for this, so an
    /// Overpass outage, a flight-mode gap or a valley nobody has mapped leaves
    /// the screen exactly as it was; the next open tries again.
    private func loadTrailBreakdowns() async {
        guard let trailGraphProvider, hike.needsTrailBreakdowns else { return }
        let read = line.show(hike, selection: selectedLine, followedBy: lineStoreWatch)
        let breakdowns = await HikeTrailAnalysis.breakdowns(
            route: await read.route,
            provider: trailGraphProvider
        )
        // Nor for a line replaced while it was measured. What is measured is
        // stored on the hike, and the new line moves this task's key only once
        // it has been read: kept, an answer that landed before then stood for
        // the new line, whose own task found it stored and measured nothing.
        // A line saved elsewhere replaces the read once the store watch has
        // compared it — see ``SelectedLine/refresh()``.
        guard !Task.isCancelled, !read.isReplaced, !breakdowns.isEmpty else { return }
        // No transition and no curve of our own: SwiftUI's default animation
        // and default insertion — a fade — are what every other section that
        // appears late on this screen already uses.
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

    /// GPX metadata, the one credit that does not come from a file, and how
    /// the line was made: how many points it has, and how much of it the app
    /// worked out rather than saw. Those two closed the statistics, among
    /// figures a hiker walks by, and are facts about the file.
    ///
    /// ``Hike/importedAuthorName`` is a name a person typed into this app in
    /// order to be credited by it, and until this row existed it was collected
    /// at the moment of saving and then drawn nowhere: the preview screen is
    /// headed *Shared by Anna*, and the hike it saves appears in the library
    /// as one of the hiker's own. For a hike imported with no description that
    /// went further than losing a line — ``hasMetadata`` was false, so the
    /// whole section was absent and the screen had no place the credit could
    /// have been.
    ///
    /// Labelled *Shared by* rather than *Author*, and a separate row rather
    /// than a fallback into that one, because the two are different claims.
    /// ``Hike/author`` is whatever a GPX file's `<author>` element said, which
    /// this app neither vouches for nor collected; this is somebody who
    /// published a walk here. Only one of them is ever set today — the
    /// community import writes no `author` — but a row that can say which it
    /// is costs nothing and cannot mislead later.
    ///
    /// Headed *About*, as the same card is on a Maps place, and filed in the
    /// same grouped box as the statistics above it. Absent until there is a
    /// row for it, which the line's own point count is as soon as it is read.
    @ViewBuilder private var aboutSection: some View {
        let made = figures?.about ?? []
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
            // `tracker` is passed down as a reference, never read here — that's
            // what keeps this body from re-running on every auto-follow tick.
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
                    // Auto-follow owns the map pin: once the finger lifts, hand
                    // it back so the pin doesn't sit at a stale scrub position
                    // fighting the live location puck.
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

    /// How far along the trail the tracked position is, and the walk under way,
    /// in one card — the card Maps' navigation draws its time and distance
    /// in — while the hiker is on the trail or hiking it: see
    /// ``HikeProgressCard``.
    /// Like the chart, it is handed `tracker` and the session as references
    /// this body never reads, so the per-fix auto-follow update redraws the
    /// bar and nothing above it.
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

    /// Builds the profile and the statistics from the line on screen, then
    /// follows the hiker along it: the work a new line restarts.
    ///
    /// The line is ``line``'s, read off the main actor and shared with the
    /// map while this hike is the selected one. Nothing here reads
    /// `hike.route`, which after any save to the store decoded the whole
    /// line on the main actor again.
    private func prepareLine() async {
        let read = line.show(hike, selection: selectedLine, followedBy: lineStoreWatch)
        let revision = line.revision
        // The handlers below match fixes against whatever `profile`
        // holds, so a profile of the old line must not outlive the edit
        // while the new one is built. Only when the line has changed:
        // coming back from a pushed screen restarts this task too, and
        // blanking the chart for that would be a flicker for nothing.
        if preparedLine?.revision != revision {
            profile = nil
        }
        let prepared: HikeDetailPreparedContent
        do throws(CancellationError) {
            prepared = try await HikeDetailPreparation.prepare(reading: read)
        } catch {
            return
        }
        // The build can finish just as a newer line cancels it, and must
        // not then overwrite what the newer run is about to write.
        guard !Task.isCancelled else { return }
        let built = prepared.profile
        let along = PreparedLine(revision: revision, line: prepared.line, walkRevision: prepared.walkRevision)
        // With what was built from it, so the card is drawn once for both.
        line.land(prepared.line, from: read)
        profile = built
        preparedLine = along
        figures = prepared.figures
        segments = prepared.segments
        // Place the tracker at the start of the track, on both graph and map.
        tracker.trackerDistance = 0
        tracker.clearLiveMatch()
        follow.anchor = nil
        follow.search = OffRouteSearchPolicy()
        // Through the same policy as the Follow switch: with Follow on the
        // pin is the live location's, and a pin at the trailhead would read
        // as the hiker's position until an on-route fix cleared it (#1773).
        // A line with no points (a first read that failed, while it is
        // tried again) has nowhere for the pin, and the policy would leave
        // the last hike's where it was on a map that no longer draws it.
        if built.coordinate(atDistance: 0) == nil {
            highlight.move(to: nil)
        } else {
            placeHighlight(autoFollowEnabled: hike.autoFollowEnabled, profile: built, trackerDistance: 0)
        }
        refreshStoredBytes(along: prepared.line.route)
        // Auto-save follows the hike the map draws. When that is no longer
        // this one — an import or a recording took the selection with this
        // screen up — announcing it would point auto-save at the wrong tiles
        // and take the map's read of the line for this hike. Coming back
        // from a pushed screen lands here too, and is no selection, so a
        // hike whose saved map was deleted stays held down.
        if lineStoreWatch.follows(hike) {
            autoSave.reannounceSelection(hike)
        }
        // The maker's save lands here, and a hiker standing still sends
        // no fix to notice the edit by: a walk along the old line must not
        // be shown against the new one.
        walkSession.endIfRouteChanged(knowing: (hike.id, prepared.walkRevision))
        // Keep the first live fix from racing the widget's initial trail snapshot.
        await backgroundTracker.waitForSelectionPublish()
        await followLocation(profile: built, along: along)
    }

    // MARK: Auto-follow

    /// Projects each published fix onto the route while following is on or
    /// this hike has a walk under way. Only following moves the chart and
    /// persistent tracker; the walk and its feeds keep taking matches either
    /// way. Runs while this hike stays selected; cancelled when it changes.
    ///
    /// Driven by ``LocationManager/fixes`` rather than by a 1 Hz timer: the
    /// source publishes only when the hiker has moved, so this stops entirely
    /// while they are standing still instead of re-deriving the same match
    /// through every rest stop. The two moments that used to depend on
    /// the next tick — a scrub ending, and auto-follow being switched on —
    /// are handled by the `onChange` handlers in `body`.
    private func followLocation(profile: RouteProfile, along prepared: PreparedLine) async {
        await backgroundTracker.whileScreenFollows(hike.id, isMatching: { matchesFixes }, {
            for await _ in locationManager.fixes {
                updateLiveFollow(profile: profile, along: prepared)
            }
        })
    }

    /// Whether a fix is matched against the line at all: with Follow on, or
    /// with this hike being walked.
    private var matchesFixes: Bool {
        hike.autoFollowEnabled || walkSession.isWalking(hike.id)
    }

    /// Puts the map pin where ``FollowInteractionPolicy`` says: the live
    /// location's with Follow on, so nothing is drawn until a fix matches,
    /// and `trackerDistance` along `profile` with it off. A scrub keeps its
    /// pin under the finger.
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

    /// The no-match half of ``updateLiveFollow(profile:along:)``: clears the live dot
    /// and tells the widget feed what became of the fix, which decides with
    /// its own thresholds whether there is anything to show.
    ///
    /// - Parameter offRoute: the match for a fix that was found, but too far
    ///   from the line to draw or to count towards the walk. Passed on rather
    ///   than dropped, because how far off it fell is exactly what the
    ///   off-trail reminder waits for, and the tracker applies its own
    ///   thresholds to it. `nil` for a fix too inaccurate to match, which says
    ///   nothing about where the hiker is — see ``OffTrailWatch``.
    private func clearLiveFollow(
        profile: RouteProfile,
        along prepared: PreparedLine,
        offRoute: (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)? = nil
    ) {
        // A run of off-route fixes clears a match that is already gone, which
        // writes nothing the graph reads — see ``TrackerState/clearLiveMatch()``.
        tracker.clearLiveMatch()
        // An active walk still reports losing the route with its chart off.
        // A paused walk is left alone: the widget says Paused, and that stands.
        if matchesFixes, walkSession.publishes(hikeID: hike.id) {
            backgroundTracker.publishLiveFix(
                hike: hike,
                profile: profile,
                match: offRoute,
                line: prepared.line,
                walk: walkSession.payload(for: hike.id)
            )
        }
    }

    /// Matches the latest fix against `profile`, and hands the walk and the
    /// widget the line `prepared` holds, which `profile` was built from, so
    /// that neither reads it from the hike — see ``ShownLine``.
    private func updateLiveFollow(profile: RouteProfile, along prepared: PreparedLine) {
        // Split from the match below so only a fix that actually reached the
        // matcher feeds the search policy: a fix too inaccurate to match says
        // nothing about where the hiker is relative to the route, and must
        // neither re-arm the whole-route search nor spend one of the fixes
        // that delays it.
        // Before the match, so a walk left unmatched for six hours is closed
        // on the fix that would otherwise have quietly extended it.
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
            on: profile,
            to: fix,
            scope: searchScope
        )
        guard let fix else {
            clearLiveFollow(profile: profile, along: prepared)
            return
        }
        let onRoute = (match?.offRouteMeters ?? .greatestFiniteMagnitude)
            <= RouteProfile.followMatchThresholdMeters
        follow.search.record(matched: onRoute, scope: searchScope)
        guard onRoute, let match else {
            // Leaving the route is what rearms auto-start after an End: the
            // hiker is off this trail, so coming back to it is a new walk.
            walkSession.recordOffRoute(hikeID: hike.id)
            clearLiveFollow(profile: profile, along: prepared, offRoute: match)
            return
        }
        // The walk is proposed here, on the first matched fix with following
        // on, starts once later ones show the hiker moving along the route,
        // and this is where every match after that extends it. Selection
        // alone starts nothing.
        let completedWalk = walkSession.recordForegroundMatch(
            hike: hike,
            profile: profile,
            distance: match.distanceAlongRoute,
            accuracy: fix.horizontalAccuracy,
            revision: prepared.walkRevision,
            at: fix.timestamp
        )
        if hike.autoFollowEnabled {
            updateLiveTracker(distance: match.distanceAlongRoute, coordinate: match.coordinate)
        }
        // A paused walk still moves the dot above, and publishes nothing. Nor
        // does the fix that just completed a walk: with the record gone the
        // two questions below say "publish, with no walk", which is a fresh
        // plain follow over the finished panel the end has already queued.
        guard !completedWalk, walkSession.publishes(hikeID: hike.id) else { return }
        backgroundTracker.publishLiveFix(
            hike: hike,
            profile: profile,
            match: match,
            line: prepared.line,
            walk: walkSession.payload(for: hike.id)
        )
    }

    /// Updates only the detail's live display. Scrubbing parks the manual
    /// tracker without suspending the walk's widget or Lock Screen feed.
    ///
    /// - Parameter coordinate: where the match's projection fell, which a
    ///   photo or a place added now is pinned to rather than to a point read
    ///   back from `distance` — see ``TrackerState/liveMatch``.
    private func updateLiveTracker(distance: Double, coordinate: CLLocationCoordinate2D) {
        tracker.showLiveMatch(at: distance, on: coordinate)
        // Don't fight an in-progress manual scrub; the live dot still moves,
        // but the persistent tracker stays under the user's finger.
        guard FollowInteractionPolicy.appliesMatchToPersistentTracker(
            isScrubbing: isScrubbing
        ) else {
            return
        }
        // Skip the tracker write when the projected position hasn't actually
        // moved (e.g. paused, or GPS noise below the route-matching
        // resolution) — the guard ``TrackerState/showLiveMatch(at:on:)``
        // keeps, for the reason it gives.
        if tracker.trackerDistance != distance {
            tracker.trackerDistance = distance
        }
        // Auto-follow owns the map: the live location puck already shows
        // where the user is, so the custom pin stays hidden here rather than
        // sitting on top of (and fading against) it. It only reappears while
        // the user is scrubbing the elevation graph, to compare other
        // sections of the trail. Clearing an already-clear highlight is free —
        // `move(to:)` does the comparison this path used to do by hand.
        highlight.move(to: nil)
    }

}
