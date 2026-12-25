//
//  SheetPresentation.swift
//  OpenHikes
//
//  Where the sheet rests, what is pushed into it, and what is typed at the top
//  of it. In a reference type and not `@State` on `OpenHikesView`, which every
//  push, drag and keystroke would then re-run (*Render isolation, in practice*
//  in `AGENTS.md`).
//
//  **A body reads the flags, never ``path`` or ``detent``.** Each flag is
//  coarser than what it is derived from, so most pushes and drags change none.
//  The one body that reads the detent is the sheet's own presentation: see
//  ``detentBinding``.
//

import OpenHikesData
import SwiftUI

/// The shape the sheet's contents are drawn in, by the rule in
/// ``init(windowSize:isCompactHeight:)``.
///
/// At a compact height a sheet left to adapt, as the map's is, goes
/// full-screen with its detents ignored, so the panel takes its place. One
/// that opts out with `.presentationCompactAdaptation(.none)`, as the place
/// cards do, stays a sheet and keeps every detent but `.medium`, measured on
/// iOS 18.6 and 27 and held by `OrientationUITests+PlaceCard.swift`.
enum SheetLayout {
    /// A detented sheet over the map, for a window too narrow for a map beside
    /// a panel.
    case bottomSheet
    /// A panel down the leading edge, with the map beside it.
    case sidePanel
}

@Observable
final class SheetPresentation {
    /// Height of the compact detent, where only the search field shows.
    static let compactDetentHeight: CGFloat = 80
    static let compactDetent: PresentationDetent = .height(compactDetentHeight)
    static let detents: Set<PresentationDetent> = [compactDetent, .medium, .large]

    /// The sheet's navigation stack. The setter brings the flags up to date,
    /// because `NavigationStack` writes here too when the hiker swipes back.
    ///
    /// **Written last, and once.** A navigation that also moves the selection
    /// or the detent writes those first and this at the end, in one assignment.
    /// Outside a tap each write updates the view graph at once, so one that
    /// comes after this is a second pass in the same frame, and the stack
    /// updates twice: "tried to update multiple times per frame". Measured on
    /// opening the maker.
    var path: [SheetRoute] {
        get {
            access(keyPath: \.path)
            return storedPath
        }
        set {
            // How many of the pushed screens stay the ones they were, for the
            // side panel's height — see ``SidePanelFit/show(depth:keeping:)``.
            let kept = zip(storedPath, newValue).prefix { $0 == $1 }.count
            // A photograph belongs to the screen it was opened from, and that
            // screen is going, or has another over it.
            if newValue != storedPath { photoGallery.close(.givingWay) }
            withMutation(keyPath: \.path) { storedPath = newValue }
            pathDidChange(keeping: kept)
        }
    }

    /// Where the sheet rests. The sheet writes it too, when it is dragged.
    var detent: PresentationDetent {
        get {
            access(keyPath: \.detent)
            return storedDetent
        }
        set {
            guard newValue != storedDetent else { return }
            withMutation(keyPath: \.detent) { storedDetent = newValue }
            recomputeDetentFlags()
        }
    }

    /// What is typed in the sheet's search field. Raw and not behind a flag,
    /// because its readers draw the characters. `OpenHikesView` and `MapSheet`
    /// must not read it in their bodies, or each keystroke re-runs them.
    var searchText = ""

    /// Drives the search field's `TextField`.
    var searchTextBinding: Binding<String> {
        Binding(get: { self.searchText }, set: { self.searchText = $0 })
    }

    /// Whether the recording screen is the one on top.
    private(set) var isRecordingPresented = false

    /// The hike whose own screen is the one on top, or `nil` while it is
    /// anything else.
    private(set) var presentedHikeID: UUID?

    /// Whether anything at all is pushed over the sheet's root.
    private(set) var hasPushedScreen = false

    /// Whether the trail maker is the screen on top, when a tap on the map puts
    /// a point there. Derived from the path and not from the screen's
    /// `onDisappear`, which comes only after a pop's animation: a tap during it
    /// would add to a trail the hiker has just left.
    private(set) var isTrailDraftPresented = false

    /// True at the smallest detent, where only the search field shows. Never
    /// true in a side panel.
    private(set) var isCompact: Bool

    /// True where the contents have the full height available to them: the
    /// largest detent, or a side panel.
    private(set) var isFullHeight: Bool

    /// True at the middle detent, the only one ``SheetMetrics`` learns a
    /// resting height for. Never true in a side panel.
    private(set) var isAtMiddleDetent: Bool

    /// Whether the sheet is up. Read only by the modifier that presents it
    /// (`MapSheetPresenter.swift`), never by `OpenHikesView`.
    ///
    /// **Down until the window's shape is known**, which is after the first
    /// body pass (``SheetLayoutReader``), or a launch into a side panel's
    /// window raises the sheet beside the panel for a second. The first write
    /// of ``layout`` decides it, and the modifier follows the layout after that.
    var isSheetPresented = false

    /// Whether ``layout`` has been written yet.
    @ObservationIgnored private var hasReportedLayout = false

    /// Which shape the contents are drawn in. Written by ``SheetLayoutReader``
    /// alone.
    var layout: SheetLayout {
        get {
            access(keyPath: \.layout)
            return storedLayout
        }
        set {
            // Before the guard: a phone held upright starts in the shape it
            // reports, and that first report still has to put the sheet up.
            if !hasReportedLayout {
                hasReportedLayout = true
                isSheetPresented = newValue == .bottomSheet
            }
            guard newValue != storedLayout else { return }
            withMutation(keyPath: \.layout) { storedLayout = newValue }
            recomputeDetentFlags()
            // The panel went with the layout: see ``SidePanelFit/forget()``.
            if newValue != .sidePanel { panelFit.forget() }
        }
    }

    /// The full-screen gallery the sheet's photographs open in. Owned here
    /// because it closes when ``path`` changes: the photographs can go with the
    /// screen they were opened from.
    @ObservationIgnored let photoGallery: PhotoGallery

    /// How tall the side panel stands, which follows the screen on top of
    /// ``path``.
    @ObservationIgnored let panelFit = SidePanelFit()
    /// Whether the library's list is showing *History*, and the history it
    /// shows. Here and not in the list, which a rotation builds again.
    @ObservationIgnored let history = ShownHistory()

    /// What the pushed screens keep over a rotation, which replaces their host,
    /// and until their routes are popped: see ``SheetRetained``. Untracked,
    /// because a lookup must not subscribe `MapSheet` to a screen's state.
    @ObservationIgnored private var sessions = SheetRetained<SheetSessionKey, any SheetSession>()
    /// Apart from ``sessions``, because it is kept by hike and not by route:
    /// for as long as any screen about the hike is up.
    @ObservationIgnored private var hikeInteractions = SheetRetained<UUID, HikeDetailInteraction>()
    /// The screens that have brought what they are about into view.
    @ObservationIgnored private var framedRoutes: Set<SheetRoute> = []

    func hikeInteraction(for hike: Hike) -> HikeDetailInteraction {
        if let interaction = hikeInteractions[hike.id] { return interaction }
        let interaction = HikeDetailInteraction()
        hikeInteractions[hike.id] = interaction
        return interaction
    }

    /// Opens a published hike's preview, on ``showCommunityPreview(_:)``'s
    /// terms. **Every push of a listing comes through here**, which keeps it on
    /// the stack once: ``isPresentingCommunityHike(_:)`` and
    /// ``communityPreview(of:)`` go by the listing, and would take two copies
    /// for one visit.
    func showCommunityHike(_ listing: CommunityListing) {
        showCommunityPreview(.communityHike(listing))
    }

    /// Opens a preview from a pin on the *Community* tab's map: a shared
    /// hike's, a Commons photograph's or a group's grid.
    ///
    /// The one in front stays as it is, and one further down is popped back to.
    /// Another replaces the open one and whatever is over it, because Back to a
    /// preview the hiker had left would move the map to it. A photograph opened
    /// from a group's grid is the grid's own append: see
    /// `MapSheet+CommonsPhotos.swift`.
    func showCommunityPreview(_ route: SheetRoute) {
        // Anything else on the stack stays: an owned hike, the recorder.
        show(route, replacing: \.isCommunityPreview)
    }

    /// Comes back to `route` where it is on the stack already, and otherwise
    /// pushes it, in place of every screen `isReplaced` names.
    func show(_ route: SheetRoute, replacing isReplaced: (SheetRoute) -> Bool = { _ in false }) {
        guard path.last != route else { return }
        // Before either branch, because the hiker can have dragged the sheet
        // down over a screen that is popped back to.
        makeRoomForTheMap()
        // Built aside and assigned once: see ``path``.
        var next = path
        if let open = next.firstIndex(of: route) {
            next.removeSubrange((open + 1)...)
        } else {
            next.removeAll(where: isReplaced)
            next.append(route)
        }
        path = next
    }

    /// Opens a published hike: the hiker's own copy of it when they have one,
    /// and the preview when they do not. The map's pins and the sheet's rows
    /// both come through here, so one hike opens one screen from either.
    ///
    /// - Parameters:
    ///   - imported: The hiker's copy, which the caller looks up.
    ///   - selectedHike: Set to that copy, because the selection is what draws
    ///     its route on the map. A binding, because an `inout` is written back
    ///     only as this returns, which is after ``path``.
    func open(
        _ listing: CommunityListing,
        importedAs imported: Hike?,
        selectedHike: Binding<Hike?>
    ) {
        guard let imported else {
            showCommunityHike(listing)
            return
        }
        selectedHike.wrappedValue = imported
        showDrawnRoute(imported)
    }

    /// Opens the hike whose line was tapped on the map, which is the selected
    /// one already. A jump and not a step deeper, so the path is assigned and
    /// Back does not land on whatever screen was up. Not where that is the path
    /// already, because an equal one still updates the stack.
    func showDrawnRoute(_ hike: Hike) {
        makeRoomForTheMap()
        let route = SheetRoute.hike(hike)
        guard path != [route] else { return }
        path = [route]
    }

    /// Whether `listing`'s preview is the screen the hiker is on, which an
    /// import asks before it navigates. The top of the stack and not membership
    /// in it, because that navigation assigns the whole path, and would take
    /// away a screen opened over the preview since.
    func isShowingCommunityHike(_ listing: CommunityListing) -> Bool {
        path.last == .communityHike(listing)
    }

    /// Whether `listing`'s preview is anywhere on the stack, which a
    /// disappearing preview asks: SwiftUI takes a pushed-over screen out as it
    /// does a popped one, and only a pop may clear the preview's line and
    /// photographs.
    func isPresentingCommunityHike(_ listing: CommunityListing) -> Bool {
        path.contains(.communityHike(listing))
    }

    /// Goes back to the list from `route`, whose screen is done with, where it
    /// is the one on top. One opened over it stays, and only `route` goes from
    /// under it.
    func leave(_ route: SheetRoute) {
        // Not where it has gone already: an equal path still updates the stack.
        guard path.contains(route) else { return }
        path = path.last == route ? [] : path.filter { $0 != route }
    }

    /// The object `route`'s screen keeps, made the first time it is asked for
    /// and ended when the route leaves the path. Kept by route and type, so one
    /// screen can keep two kinds of object.
    ///
    /// Asked in a body, so it neither publishes anything nor reads anything
    /// observed.
    func session<Session: SheetSession>(for route: SheetRoute, making make: () -> Session) -> Session {
        let key = SheetSessionKey(route: route, kind: ObjectIdentifier(Session.self))
        let held = sessions[key]
        if let session = held as? Session { return session }
        assert(held == nil, "\(Session.self) was asked for, and \(String(describing: held)) is filed for it")
        let session = make()
        sessions[key] = session
        return session
    }

    /// The visit to `listing`'s preview.
    func communityPreview(of listing: CommunityListing) -> CommunityPreviewSession {
        session(for: .communityHike(listing)) { CommunityPreviewSession(listing: listing) }
    }

    /// The review of a queued hike.
    func review(
        of pending: CommunityPendingSubmission,
        in queue: CommunityReviewQueue
    ) -> CommunityHikeReviewSession {
        session(for: .pendingSubmission(pending)) { CommunityHikeReviewSession(pending: pending, queue: queue) }
    }

    /// The same, for a queued set of contributed photographs.
    func review(
        of pending: CommunityPendingPhotos,
        in queue: CommunityReviewQueue
    ) -> CommunityReviewDecisions<CommunityPhotoContribution> {
        session(for: .pendingPhotos(pending)) {
            CommunityReviewDecisions(
                submissionID: pending.photoSubmissionID,
                listing: pending.prospectiveListing,
                queue: queue
            )
        }
    }

    /// Whether this is the first time since `route` was pushed that its screen
    /// asks to bring what it is about into view. Not the screen's own `@State`,
    /// which a rotation drops: the screen would ask again, and take the camera
    /// off wherever the hiker had moved it.
    func claimsFirstFraming(of route: SheetRoute) -> Bool {
        framedRoutes.insert(route).inserted
    }

    @ObservationIgnored private var storedPath: [SheetRoute] = []
    @ObservationIgnored private var storedDetent: PresentationDetent
    @ObservationIgnored private var storedLayout: SheetLayout = .bottomSheet
    /// - Parameter photoGallery: The gallery photographs open in. The default
    ///   puts nothing on screen, for the suites. The app's is
    ///   ``PhotoGallery/live()``.
    init(detent: PresentationDetent? = nil, photoGallery: PhotoGallery = PhotoGallery()) {
        self.photoGallery = photoGallery
        let initial = detent
            ?? (AppLaunchEnvironment.launch.startsWithExpandedSheet ? .medium : Self.compactDetent)
        storedDetent = initial
        isCompact = initial == Self.compactDetent
        isFullHeight = initial == .large
        isAtMiddleDetent = initial == .medium
    }

    /// Drives `NavigationStack`, which calls the getter in its own update, so
    /// the stack reads ``path`` and the body that hands it the binding does not.
    ///
    /// **Except while it is being made**: `Binding(get:set:)` calls its getter
    /// at once, inside `MapSheet`'s body, so that call is answered from
    /// untracked storage. Every later one must be tracked, or a path written
    /// from outside never reaches the stack.
    ///
    /// **Made once and kept.** A binding built on every pass is a new input to
    /// the stack, and a pass in the same frame as a push then updates it twice:
    /// see ``path``.
    @ObservationIgnored private(set) lazy var pathBinding = makePathBinding()

    /// A method and not the `lazy var`'s initializer, where the closures would
    /// need an explicit `@MainActor`: Swift 6.3, which CodeQL builds with,
    /// crashes converting such a closure to `@isolated(any)`.
    private func makePathBinding() -> Binding<[SheetRoute]> {
        isMakingPathBinding = true
        defer { isMakingPathBinding = false }
        return Binding(
            get: { [weak self] in
                guard let self else { return [] }
                return isMakingPathBinding ? storedPath : path
            },
            set: { [weak self] in self?.path = $0 }
        )
    }

    /// True only while ``makePathBinding()`` is running.
    @ObservationIgnored private var isMakingPathBinding = false

    /// Drives `.presentationDetents(_:selection:)`.
    ///
    /// **Built afresh on every pass and read as it is built, on purpose**,
    /// unlike ``pathBinding``. That read makes the `.sheet` modifier's body a
    /// reader of ``detent``, so a detent written from code hands the
    /// presentation a new binding. Without it the detent changes and the sheet
    /// does not move.
    var detentBinding: Binding<PresentationDetent> {
        Binding(get: { self.detent }, set: { self.detent = $0 })
    }

    /// Puts the sheet at its middle detent, where the map's framing measures it
    /// (``MapView/Coordinator/obstructionInsets(in:)``). Whatever asks the
    /// camera to move, or pushes a screen from the map, calls this first.
    ///
    /// From `.large` as well as from compact: the first covers the map, and the
    /// second has room for the search field alone.
    func makeRoomForTheMap() {
        guard detent != .medium else { return }
        withAnimation { detent = .medium }
    }

    /// - Parameter kept: How many of the pushed screens are the ones that
    ///   were there before the change.
    private func pathDidChange(keeping kept: Int) {
        let stack = storedPath
        let leftHikes = hikeInteractions.release { id in stack.contains { $0.shows(hikeID: id) } }
        for interaction in leftHikes { interaction.end() }
        for session in sessions.release(keeping: { stack.contains($0.route) }) { session.end() }
        framedRoutes = framedRoutes.filter { stack.contains($0) }
        isRecordingPresented = storedPath.last == .recording
        presentedHikeID = if case let .hike(hike)? = storedPath.last { hike.id } else { nil }
        isTrailDraftPresented = storedPath.last == .trailDraft
        hasPushedScreen = !storedPath.isEmpty
        panelFit.show(depth: storedPath.count, keeping: kept)
    }

    /// The three coarse flags, from the detent *and* the layout. A side panel
    /// keeps the detent for the sheet to come back to, and answers for none of
    /// it.
    private func recomputeDetentFlags() {
        let isPanel = storedLayout == .sidePanel
        isCompact = !isPanel && storedDetent == Self.compactDetent
        isFullHeight = isPanel || storedDetent == .large
        isAtMiddleDetent = !isPanel && storedDetent == .medium
    }
}
