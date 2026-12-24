//
//  CommunityHikeView.swift
//  OpenHikes
//
//  Somebody else's hike, before it is yours: the screen between a row in the
//  *Community* tab and a hike in the library. A listing already in the library
//  opens the hiker's own copy instead: see
//  ``SheetPresentation/open(_:importedAs:selectedHike:)``.
//
//  The line is on the map (`MapCommunityRoutes.swift`). The page is the hike
//  detail screen's, in its order and out of its views, none of which takes a
//  `Hike`. What changes a hike somebody owns is left out: color, pattern,
//  offline maps, walks.
//
//  Surface, difficulty and missing heights are read when the route lands and
//  kept for the visit only. One that fails leaves its section out.
//
//  A visit outlives this view: ``CommunityPreviewSession`` holds what was
//  loaded, the tasks loading it and the directory they download into.
//
//  Report and Block are here and not on the row, because this is where the
//  content is seen, and in the toolbar, so that a listing whose route never
//  loads can still be reported.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData
import SwiftUI

struct CommunityHikeView: View {
    private static let photoTileSize: CGFloat = 96

    /// This visit. Kept by ``SheetPresentation`` until the route is popped, so
    /// the screen a turn of the phone builds draws the same answer.
    let session: CommunityPreviewSession
    var listing: CommunityListing { session.listing }
    let transport: any CommunityTransporting
    /// The hiker's own block list, written here and read by the lists behind
    /// this screen.
    let blockList: CommunityBlockList
    /// The browser behind the map, told what this preview has to draw there.
    /// **Written and never read**, which keeps this screen out of the map's
    /// redraw path.
    let browser: CommunityBrowser
    /// Read for one thing: whether this account may take a published hike down.
    /// See ``CommunityReviewQueue/isReviewer``.
    var review: CommunityReviewQueue?
    /// Called with the imported hike, so the caller can pop this screen and
    /// open the real one.
    let onImport: (Hike) -> Void
    /// Called once this author has been blocked or the hike taken down, so the
    /// caller can pop this screen.
    let onBlock: () -> Void
    /// Called with the whole strip and the picture that was tapped, to open the
    /// gallery. The photographs are files of this visit's.
    var onOpenPhoto: ([CommunityGalleryPhoto], Int) -> Void = { _, _ in /* no-op default */ }
    /// Whether this screen is still on the navigation stack while it is
    /// disappearing: pushed over or turned, rather than left. Injected, because
    /// SwiftUI reports all of them the same way. It decides only whether the
    /// map's line goes.
    var remainsPushed: () -> Bool = { false }
    /// The walking graph behind the Surface and Difficulty sections. `nil`
    /// leaves both absent and asks nothing.
    var trailGraphProvider: (any TrailGraphProviding)?

    @Environment(\.modelContext) var context
    @State private var isReporting = false
    @State private var isConfirmingBlock = false
    @State private var isConfirmingTakeDown = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Outside the switch, because it is there once the route has
                // been walked and not once it was fetched.
                elevationSection
                header
                switch session.phase {
                case .loading:
                    loadingState
                case .failed(let failure):
                    failureState(failure)
                case .loaded(let detail):
                    // Filtered on the draw. See ``visible(_:)``.
                    loadedState(visible(detail))
                }
            }
            .padding()
        }
        .softScrollEdgeEffect(for: .top)
        .fitsSidePanel()
        .navigationTitle(listing.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { actionsToolbarItem }
        .sheet(isPresented: $isReporting) {
            CommunityReportSheet(listing: listing)
        }
        // Not from the menu's closure: a dialog attached inside a `Menu` goes
        // with the menu when it closes, which is as the item is tapped.
        .confirmationDialog(
            blockPrompt,
            isPresented: $isConfirmingBlock,
            titleVisibility: .visible
        ) {
            Button("Block", role: .destructive) { block() }
                .accessibilityIdentifier("community-block-confirm")
            Button("Cancel", role: .cancel) { /* intentionally empty */ }
        } message: {
            Text("""
            Their hikes stop appearing on this device. You can undo this in \
            Settings. Blocking doesn’t report the hike or take it down.
            """)
        }
        .confirmationDialog(
            "Take this hike down?",
            isPresented: $isConfirmingTakeDown,
            titleVisibility: .visible
        ) {
            Button("Take Down", role: .destructive) { takeDown() }
                .accessibilityIdentifier("community-take-down-confirm")
            Button("Cancel", role: .cancel) { /* intentionally empty */ }
        } message: {
            Text("""
            It stops appearing for everybody, and the route and photographs \
            behind it are deleted for good. This can’t be undone.
            """)
        }
        .communityFailureAlert("Couldn’t take it down", failure: Bindable(session).takeDownFailure)
        .unlistedCleanupAlert(failure: Bindable(session).unlistedCleanupFailure) { failure in
            Text("""
            The hike no longer appears for anybody, but the copy stored with its \
            submission couldn’t be deleted. \(failure.recoverySuggestion ?? failure.localizedDescription) \
            To finish, take it down again before leaving this hike — once you leave, \
            the app can’t reach that copy.
            """)
        }
        .onAppear {
            // `try?`: this only decides which button is drawn. A store that
            // cannot answer offers *Save*, and the import refuses.
            session.existingHike = try? CommunityImport.existingImport(of: listing.id, in: context)
            // Before the route exists, so that a fetch landing after the hiker
            // backed out is ignored.
            browser.preview.opened(listing)
            // Coming back to this screen, or up in the other host, with the
            // answer the visit already has: the load is not asked again, so
            // nothing else would give the map its line. After the call above,
            // which retires the previous preview's.
            if case .loaded(let detail) = session.phase {
                browser.preview.loaded(detail.route, of: listing)
                // The filtered answer the strip draws, so that a pin and the
                // page it opens are one picture.
                publishPhotoPins(visible(detail))
                publishChartPosition()
            }
            // Last, so that the map knows which hike it is about first. Held by
            // the visit and not run by a `.task`, which a turn of the phone
            // would cancel. See ``CommunityPreviewSession/startLoading(_:)``.
            session.startLoading { await load() }
        }
        // Both are decided in the gallery over this screen, and nothing else
        // would tell the map.
        .onChange(of: blockList.blockedIDs) { republishPhotoPins() }
        .onChange(of: review?.takenDownContributions) { republishPhotoPins() }
        .onDisappear {
            // Neither a screen pushed over this one nor a turn of the phone is
            // the hiker leaving, so the map keeps the line. The downloads go
            // with the route: see ``CommunityPreviewSession/end()``.
            guard !remainsPushed() else { return }
            browser.preview.closed(listing)
        }
    }
}

// MARK: - The toolbar

private extension CommunityHikeView {
    /// Everything this screen can do that is not scrolling it: a menu on a hike
    /// somebody shared, and the import alone on a curated route.
    ///
    /// An OSM relation has no author to block and no record a reviewer could
    /// delete. A wrong one is corrected where ``curatedAttribution`` links to.
    @ToolbarContentBuilder var actionsToolbarItem: some ToolbarContent {
        if !listing.isCurated {
            ToolbarItem(placement: .primaryAction) { actionsMenu }
        } else if case .loaded(let detail) = session.phase {
            ToolbarItem(placement: .primaryAction) { importToolbarButton(detail) }
        }
    }

    /// Adding the hike, reporting it, and blocking its author.
    var actionsMenu: some View {
        Menu {
            importMenuItem

            Button {
                isReporting = true
            } label: {
                Label("Report Hike", systemImage: "exclamationmark.bubble")
            }
            .accessibilityHint("Tells the reviewer something is wrong with it")
            .accessibilityIdentifier("community-report-button")

            Button(role: .destructive) {
                isConfirmingBlock = true
            } label: {
                Label(blockActionTitle, systemImage: "hand.raised.slash")
            }
            .accessibilityHint("Hides their hikes on this device")
            .accessibilityIdentifier("community-block-button")

            // Only for an account the server has let read the queue. Not the
            // permission check, which is on the record type: an ordinary hiker
            // should not be offered a control that can only fail.
            if let review, let submissionID = listing.submissionID, review.isReviewer {
                Divider()
                Button(role: .destructive) {
                    isConfirmingTakeDown = true
                } label: {
                    Label("Take Down", systemImage: "trash")
                }
                .disabled(review.isDeciding(submissionID))
                .accessibilityHint("Unlists it for everybody and deletes the submission")
                .accessibilityIdentifier("community-take-down-button")
            }
        } label: {
            // A spinner while the import runs, because the menu closes on the
            // tap that starts it and the page's button may be out of sight.
            if session.isImporting {
                ProgressView()
            } else {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
        .accessibilityLabel("Add, report or block")
        .accessibilityValue(session.isImporting ? Text(importButtonTitle) : Text(verbatim: ""))
        .accessibilityIdentifier("community-actions-menu")
    }

    /// The import on its own, where it is the only action there is. Drawn only
    /// once the route is here, and filtered: see ``importMenuItem``.
    func importToolbarButton(_ detail: CommunityHikeDetail) -> some View {
        Button {
            performImport(visible(detail))
        } label: {
            if session.isImporting {
                ProgressView()
            } else {
                Label(importButtonTitle, systemImage: session.existingHike == nil ? "plus" : importGlyph)
            }
        }
        .disabled(session.isImporting)
        .accessibilityLabel(importButtonTitle)
        .accessibilityIdentifier("community-import-toolbar-button")
    }

    /// The import, at the top of the menu. Drawn only once the route is here,
    /// because the route is what there is to import.
    @ViewBuilder var importMenuItem: some View {
        if case .loaded(let detail) = session.phase {
            Button {
                // Filtered, or the import would copy a blocked contributor's
                // pictures into the library. See ``visible(_:)``.
                performImport(visible(detail))
            } label: {
                Label(importButtonTitle, systemImage: importGlyph)
            }
            .disabled(session.isImporting)
            .accessibilityIdentifier("community-import-menu-button")

            Divider()
        }
    }

    /// "Block Anna", or "Block This Hiker" when they published without a name.
    /// The name is a label and never what is blocked. See
    /// ``CommunityBlockList``.
    var blockActionTitle: String {
        listing.authorName.isEmpty
            ? String(localized: "Block This Hiker")
            : String(localized: "Block \(listing.authorName)")
    }

    var blockPrompt: String {
        listing.authorName.isEmpty
            ? String(localized: "Block this hiker?")
            : String(localized: "Block \(listing.authorName)?")
    }

    /// Unlists this hike for everybody and deletes what is behind it.
    ///
    /// The row is taken off the list here, by
    /// ``CommunityBrowser/forgetTakenDown(_:)``: nothing filters a deleted hike
    /// when it is read, as a block does.
    ///
    /// A throw means nothing was removed, and the screen says so and stays.
    /// ``CommunityTakedownOutcome/complete`` leaves.
    /// ``CommunityTakedownOutcome/unlisted(cleanupFailure:)`` stays too: the
    /// submission is still there, and this menu is the only way to ask again,
    /// because the listing can no longer be opened.
    func takeDown() {
        // The item is drawn only for a reviewer, who always has a queue.
        guard let review else { return }
        Task {
            guard let outcome = await session.takeDown(in: review) else {
                // The transport threw, and
                // ``CommunityPreviewSession/takeDownFailure`` says so, or a
                // decision about the submission was already out.
                if session.takeDownFailure != nil { HapticMoment.outcomeFailed.play() }
                return
            }
            // Either way the listing is gone.
            browser.forgetTakenDown(listing)
            switch outcome {
            case .complete:
                HapticMoment.outcomeSucceeded.play()
                onBlock()
            case .unlisted:
                // ``CommunityPreviewSession/unlistedCleanupFailure`` says what
                // is left.
                HapticMoment.outcomeFailed.play()
            }
        }
    }

    /// Blocks the author and leaves, because what is on this screen is now
    /// hidden everywhere else.
    func block() {
        blockList.block(listing)
        // Before the pop, so that an import still in flight finds it set when
        // it lands. See ``performImport(_:)``.
        session.wasAuthorBlocked = true
        onBlock()
    }
}

// MARK: - Sections

private extension CommunityHikeView {
    var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(listing.title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(credit)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// Who to thank for this hike, and when it was walked. One published
    /// without a name shows the day alone. A curated route credits the people
    /// who mapped it, which ODbL requires; the license is reachable from
    /// ``curatedAttribution``.
    var credit: String {
        guard !listing.isCurated else { return String(localized: "From OpenStreetMap contributors") }
        let day = listing.hikeDate?.formatted(date: .abbreviated, time: .omitted)
        switch (listing.authorName.isEmpty, day) {
        case (false, let day?): return String(localized: "Shared by \(listing.authorName) · \(day)")
        case (false, nil): return String(localized: "Shared by \(listing.authorName)")
        case (true, let day?): return day
        case (true, nil): return ""
        }
    }

    var loadingState: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text("Loading route…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("community-hike-loading")
    }

    func failureState(_ failure: CommunityFailure) -> some View {
        VStack(spacing: 8) {
            Text(failure.localizedDescription)
                .font(.headline)
            if let suggestion = failure.recoverySuggestion {
                Text(suggestion)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Try Again") {
                // On the same handle as the first attempt, so that ending the
                // visit stops this one and waits for it.
                session.reload { await load() }
            }
            .glassButtonStyle()
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityIdentifier("community-hike-failure")
    }

    /// The page below the header, in ``HikeDetailView``'s order. A section with
    /// nothing in it is not drawn.
    @ViewBuilder
    func loadedState(_ detail: CommunityHikeDetail) -> some View {
        statsSummary

        // The *merged* gallery, because a trail whose author published no
        // photographs has a strip as soon as somebody else adds one. Also drawn
        // while Commons is still being asked. See ``CommonsPhotoArrivals``.
        if !detail.galleryPhotos.isEmpty || session.commonsArrivals != nil {
            photoStrip(detail)
            commonsAttribution(detail)
        }

        // What saving the hike copies into the library. See
        // ``CommunityImport``.
        SharedTrailPlaceSection(places: detail.places, route: detail.route)

        trailFactsSection
        surfaceSection
        difficultySection

        if let description = detail.trackDescription, !description.isEmpty {
            detailsSection(description)
        }

        importButton(detail)
        curatedAttribution
    }

    /// The route's shape, in the chart the hiker's own hikes draw. Its dot on
    /// the map stands on the preview's line: see
    /// ``publishChartPosition(_:along:)``.
    ///
    /// Absent when there are no heights to draw. A hike in the library says so
    /// instead (``HikeElevationPlaceholder``), because there the file is the
    /// hiker's own.
    @ViewBuilder var elevationSection: some View {
        if let profile = chartProfile {
            VStack(alignment: .leading, spacing: 6) {
                ElevationChartView(
                    profile: profile,
                    // The listing's own color, in which the map behind draws
                    // this route. See ``CommunityListing/tint``.
                    tint: listing.tint,
                    tracker: session.tracker,
                    // The statistics under this graph list both already.
                    showsExtremes: false,
                    onScrub: { distance in
                        session.tracker.trackerDistance = distance
                        publishChartPosition(distance, along: profile)
                    }
                )
                .equatable()
                // Only where it is owed: a curated route's heights came from
                // the Copernicus DEM, and a published hike's from the hiker who
                // walked it. See ``ElevationCredit``.
                if listing.isCurated {
                    Text("Elevation from \(ElevationCredit.sourceName).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("community-elevation-attribution")
                }
            }
        }
    }

    /// The profile the chart draws, or `nil` when the route has not been walked
    /// yet or carries no heights.
    var chartProfile: RouteProfile? {
        guard let profile = session.prepared?.profile, ElevationChartView.draws(profile) else { return nil }
        return profile
    }

    /// Hands the map the point `distance` along this route, where it stands the
    /// chart's dot. See ``CommunityMapPreview/scrubbed(to:of:)``.
    func publishChartPosition(_ distance: Double, along profile: RouteProfile) {
        browser.preview.scrubbed(to: profile.coordinate(atDistance: distance), of: listing)
    }

    /// The same, for wherever the chart's marker stands now: at the trailhead,
    /// or where a finger left it.
    func publishChartPosition() {
        guard let chartProfile else { return }
        publishChartPosition(session.tracker.trackerDistance, along: chartProfile)
    }

    /// What OpenStreetMap says this trail runs on. Absent until the analysis
    /// answers.
    @ViewBuilder var surfaceSection: some View {
        if let surface = session.breakdowns.surface {
            TrailSurfaceSection(breakdown: surface)
        }
    }

    @ViewBuilder var difficultySection: some View {
        if let difficulty = session.breakdowns.difficulty {
            TrailDifficultySection(breakdown: difficulty)
        }
    }

    /// What the hiker who shared this wrote about it, in the row a hike in the
    /// library gives its own description.
    func detailsSection(_ description: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Details")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            DetailRow(label: "Description", value: description)
        }
    }

    /// The hike's numbers. Nothing until the route has been walked, a moment
    /// after it lands. See ``prepare(_:)``.
    @ViewBuilder var statsSummary: some View {
        if let figures = session.prepared?.figures {
            VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
                StatStrip {
                    ForEach(figures.headline) { stat in
                        StatFigure(stat)
                    }
                }
                StatList {
                    ForEach(figures.details) { stat in
                        StatRow(stat)
                    }
                }
            }
        }
    }

    /// The photographs, each one a way into the gallery. The name is handed to
    /// the tile, because a button whose whole content is hidden has no
    /// accessibility element of its own. See ``CommunityPhotoTile/label``.
    ///
    /// What the strip draws while Commons photographs are on their way is
    /// ``CommonsPhotoArrivals``'s to say.
    func photoStrip(_ detail: CommunityHikeDetail) -> some View {
        let photos = detail.galleryPhotos
        let arrivals = session.commonsArrivals
        let owed = arrivals?.owedPlaceholders ?? []
        return VStack(alignment: .leading, spacing: 12) {
            photoStripHeading(isLoading: arrivals != nil)
            if !photos.isEmpty || !owed.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    // Lazy, because an eager stack starts a decode for every
                    // tile at once.
                    LazyHStack(spacing: 8) {
                        ForEach(photos) { photo in
                            Button {
                                onOpenPhoto(photos, photo.index)
                            } label: {
                                CommunityPhotoTile(
                                    url: photo.fileURL,
                                    size: Self.photoTileSize,
                                    label: String(
                                        localized: "Photo \(photo.index + 1) of \(photos.count)"
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("community-photo-\(photo.index)")
                        }
                        // At the end, where the Commons photographs join. Keyed
                        // apart from the photographs in this stack: see
                        // ``CommonsPhotoArrivals/owedPlaceholders``.
                        ForEach(owed) { _ in
                            CommunityPhotoTile.Placeholder(size: Self.photoTileSize)
                        }
                    }
                }
                .followsPhotoGallery { page in photos.first { $0.fileURL == page.fileURL }?.id }
            }
            if arrivals?.isSearching == true {
                commonsSearchCaption
            }
        }
    }
}

// MARK: - Work

private extension CommunityHikeView {
    func load() async {
        guard case .loading = session.phase else { return }
        // A kill reaches no teardown, so the directories it left are cleared
        // before this visit makes its own. See ``CommunityStaging``.
        CommunityStaging.sweep()
        do {
            let detail = try await Self.detail(
                of: listing,
                from: transport,
                downloadingInto: session.downloadDirectory
            )
            session.phase = .loaded(detail)
            // Before anything derived from the route: it is what the hiker is
            // waiting to see.
            browser.preview.loaded(detail.route, of: listing)
            publishPhotoPins(detail)
            // Everything below is started and not awaited, so that no request
            // holds back the route, the numbers and the author's own pictures.
            analyze(detail.route)
            loadContributions()
            loadCommonsPhotos(along: detail.route)
            loadHeights(along: detail.route)
            let prepared = await Self.prepare(detail)
            // Heights that landed while this walk was out have drawn the chart
            // already, and this answer has none.
            guard case .loaded(let shown) = session.phase, shown.route == detail.route else { return }
            session.prepared = prepared
            // The chart is up, with its marker at the trailhead, so the map's
            // dot goes there too.
            publishChartPosition()
        } catch is CancellationError {
            // The visit has ended, and there is nobody to report a failure to.
            return
        } catch {
            session.phase = .failed(CommunityFailure(error))
        }
    }

    /// Asks for the heights a route from OpenStreetMap does not carry, and puts
    /// them on the detail on screen when they land. A published hike's came
    /// with it.
    ///
    /// Not awaited, because on a poor connection the request can run for its
    /// whole budget. A route saved before they land is given them when it is
    /// next opened: see ``HikeElevationFill``.
    func loadHeights(along route: [RouteCoordinate]) {
        guard listing.isCurated else { return }
        // Only two loads at once leave one to cancel, when *Try Again* was
        // tapped twice before it went: ``CommunityPreviewSession/reload(_:)``
        // does not refuse the second.
        session.heightsTask?.cancel()
        session.heightsTask = Task {
            // The detail on screen *now*: contributions and Commons photographs
            // land on `phase` while the heights are out, and writing back an
            // earlier copy would drop them.
            let filled = await transport.filledHeights(of: route, for: listing)
            guard filled != route, !Task.isCancelled, case .loaded(var latest) = session.phase,
                  latest.route == route
            else { return }
            latest.route = filled
            session.phase = .loaded(latest)
            let prepared = await Self.prepare(latest)
            guard !Task.isCancelled, case .loaded(let shown) = session.phase, shown.route == filled else { return }
            session.prepared = prepared
            publishChartPosition()
        }
    }

    /// Asks OpenStreetMap what this route runs on and how hard it is.
    ///
    /// ``HikeTrailAnalysis`` never throws, so only `Task.isCancelled` tells a
    /// visit that has ended from a valley nobody has mapped.
    func analyze(_ route: [RouteCoordinate]) {
        guard let trailGraphProvider else { return }
        session.analysisTask = Task {
            let measured = await HikeTrailAnalysis.breakdowns(
                route: route,
                provider: trailGraphProvider
            )
            guard !Task.isCancelled, !measured.isEmpty else { return }
            withAnimation { session.breakdowns = measured }
        }
    }
}

// MARK: - The page, and clearing up after it

// `static`s taking their work rather than methods reading the visit, so that a
// suite can ask them: what each decides does not show in its result.
extension CommunityHikeView {
    /// Fetches the shared hike, and throws if nobody is waiting for it any
    /// more.
    ///
    /// ``CloudKitCommunityTransport/detail(for:downloadingInto:)`` checks
    /// cancellation before it copies the photographs and not after, so a hiker
    /// who leaves *during* the copy gets a detail back. ``load()`` would then
    /// start an analysis that nothing could cancel, because the visit has
    /// already ended.
    static func detail(
        of listing: CommunityListing,
        from transport: any CommunityTransporting,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        let detail = try await transport.detail(for: listing, downloadingInto: directory)
        try Task.checkCancellation()
        return detail
    }

    /// One walk of the route, off the main actor: the elevation profile and the
    /// figures. `nil` when it was cancelled.
    ///
    /// The distance is the route's own length and not
    /// ``CommunityListing/distanceMeters``, as in ``CommunityImport``, or the
    /// preview and the saved hike could state two lengths.
    static func prepare(_ detail: CommunityHikeDetail) async -> HikeDetailPreparedContent? {
        try? await HikeDetailPreparation.prepare(
            route: detail.route,
            distanceMeters: detail.route.lengthMeters
        )
    }

    /// Removes a preview's downloads, once nothing is still using them. Off the
    /// main actor and not waited for.
    ///
    /// - Parameter work: Everything that may still be reading from or writing
    ///   into `directory`, each waited for before anything is removed.
    static func discardDownloads(
        at directory: URL,
        after work: [Task<Void, Never>?]
    ) {
        Task.detached(priority: .utility) {
            for task in work { await task?.value }
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
