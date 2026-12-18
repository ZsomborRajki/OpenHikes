//
//  SheetPresentation.swift
//  OpenHikes
//
//  Where the sheet rests, what is pushed into it, and what is typed at the top
//  of it.
//
//  All three used to be `@State` on `OpenHikesView`: the path because a
//  widget tap has to be able to push a hike from outside the sheet, the
//  detent because `.presentationDetents(_:selection:)` is attached out there
//  too, and the search text because it was simply where the field's binding
//  was first written. That is what made opening a photo — three pushes down,
//  inside a screen that covers the whole sheet — re-evaluate the root view,
//  the sheet and the hikes list underneath it, and what made *typing a
//  character* re-evaluate the root view and everything hanging off it.
//  `@State` invalidates the view that declares it whether or not its body
//  reads it, so "the root doesn't render a photo" was never going to be
//  enough on its own; the state had to leave the view.
//
//  Held in a reference type instead, for the reason ``SheetMetrics``,
//  ``RouteStyle`` and ``MapController`` are. The difference is what is
//  published: ``path`` and ``detent`` are driven through bindings, which no
//  body reads but the one that hands the detent to the sheet's presentation —
//  on purpose; see ``detentBinding`` — and everything a view actually needs
//  to *know* is a derived flag beside them. Observation is per-property, so a
//  push from one screen to another inside the same hike changes none of those
//  flags and re-evaluates nothing above the navigation stack.
//
//  A flag here earns its place by being coarser than the thing it is derived
//  from. `hasPushedScreen` is not `path`, and `isCompact` is not `detent`:
//  that is the whole point, and a view that reads `path` or `detent` in its
//  body has quietly put the old cost back.
//
//  ``layout`` is the second input those flags are derived from. In landscape
//  the sheet is not a sheet at all — see ``MapSidePanel`` — and a panel that
//  fills its side of the screen is never compact and never at a detent,
//  whatever the stored detent happens to say. Keeping that in the flags rather
//  than at the call sites is what stops the sheet's own screens from having to
//  ask which shape they are being drawn in.
//

import OpenHikesData
import SwiftUI

/// The shape the sheet's contents are drawn in.
///
/// Not a cosmetic choice at a compact height: a sheet left to adapt, as this
/// one is, has its `.presentationDetents` ignored there, and iPhone landscape
/// is compact *height* — so the system presents the sheet full-screen. For an
/// app that keeps this sheet up permanently and re-presents it when it is
/// dismissed, that is not a taller sheet but the whole UI, with the map behind
/// it and no way back. Landscape gets a side panel instead, and so does any
/// window with room for the map beside it, an iPad's either way up — see
/// ``init(windowSize:isCompactHeight:)``, which is the whole rule.
///
/// A sheet that opts out with `.presentationCompactAdaptation(.none)` stays a
/// sheet there and keeps every detent but `.medium`, which is inactive at a
/// compact height — measured on iOS 18.6 and 27. The place cards over a map,
/// ``TrailPlaceSheet`` and ``HikePlaceAroundCard``, are such sheets, and
/// `OrientationUITests.testALandscapePlaceCardScrollsToItsLastRow` holds one
/// of them to it.
enum SheetLayout {
    /// A phone held upright, or any window too narrow for a map beside a
    /// panel: an Apple Maps-style detented sheet over the map.
    case bottomSheet
    /// A compact height, or a window with room to spare: a panel down the
    /// leading edge, with the map beside it.
    case sidePanel
}

@Observable
final class SheetPresentation {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Height of the compact detent, where only the search field shows.
    ///
    /// Lived in `OpenHikesView` and again in `MapSheet` before this type
    /// existed — one declaring the detent and the other testing for it, with
    /// nothing keeping the two numbers equal.
    static let compactDetentHeight: CGFloat = 80
    static let compactDetent: PresentationDetent = .height(compactDetentHeight)
    static let detents: Set<PresentationDetent> = [compactDetent, .medium, .large]

    /// The sheet's navigation stack.
    ///
    /// A computed property over untracked storage so the setter can recompute
    /// the flags below in the same breath as the write — including the write
    /// `NavigationStack` itself makes when the user swipes back, which no call
    /// site here would ever see.
    ///
    /// **Written last, and once.** A navigation that also moves the selection
    /// or the sheet's height writes those first and this at the end, in one
    /// assignment. From a tap it would not matter — SwiftUI folds everything a
    /// tap's action writes into one update. From anywhere else — a task
    /// reading an ``EventFeed``, an import finishing — a write here updates
    /// the view graph there and then, taking with it what was written before
    /// it and leaving what comes after for a second pass in the same frame.
    /// That second pass updates the stack again, and SwiftUI reports it:
    /// "Update NavigationRequestObserver tried to update multiple times per
    /// frame". Measured on opening the maker, which cleared the selection
    /// after the push and raised it on every open; cleared first, it raised
    /// nothing.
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

    /// Where the sheet rests. Written by the drag, by the detent picker's own
    /// write-back, and by the screens that need room.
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

    /// What is typed in the sheet's search field.
    ///
    /// Here for the reason ``path`` and ``detent`` are, and it was the last
    /// piece of the family left behind: it was `@State` on `OpenHikesView`,
    /// handed down as a binding, so every keystroke invalidated the root view
    /// — the map, the side panel, three alerts and six `onChange` handlers —
    /// for a string that only the sheet's own chrome and its hikes list draw.
    /// A body pass per character, on the screen the map is on.
    ///
    /// **Stored raw rather than behind a coarser flag, and that is not this
    /// type's rule being broken.** The rule is that a *reader* must not be
    /// woken for a change it cannot see, and the readers of this one — the
    /// field, the *Search Maps for "…"* row, and the ranking in
    /// ``MapSheetHikes`` — want the characters themselves. What they were
    /// paying for was a reader that wanted none of it. Observation is
    /// per-property, so keeping it here is the whole fix: `OpenHikesView`
    /// never reads it and is no longer woken by it, while everything that does
    /// read it is woken exactly as before.
    var searchText = ""

    /// Drives the search field's `TextField`, for the reason ``pathBinding``
    /// drives the navigation stack: the text is written by the keyboard,
    /// which no call site here would ever see.
    var searchTextBinding: Binding<String> {
        Binding(get: { self.searchText }, set: { self.searchText = $0 })
    }

    /// Whether the recording screen is the one on top. Read by the map's route
    /// selection, which draws a live recording differently from a saved hike —
    /// and by nothing else.
    private(set) var isRecordingPresented = false

    /// The hike whose own screen is the one on top, or `nil` while it is
    /// anything else. Read by the map's activity capsule, which stands down
    /// on the screen of the trail being walked, whose bar holds the same
    /// controls — see ``MapActivityCapsule``.
    private(set) var presentedHikeID: UUID?

    /// Whether anything at all is pushed over the sheet's root. What the map's
    /// camera pill and photo pins belong to: a screen, any screen, rather than
    /// a particular one — and, inverted, what the trail maker's pill is
    /// offered on, which is the whole of why those two can never both draw.
    private(set) var hasPushedScreen = false

    /// Whether the trail maker is the screen on top, which is when the map is
    /// its canvas and a tap on it means *put a point here*.
    ///
    /// Its own flag beside ``isRecordingPresented`` rather than a reading of
    /// the path, and derived from the path rather than driven by a push event,
    /// for the reason that one is: a pop's `onDisappear` arrives only after
    /// the animation, so a tap during a back navigation would put a point on
    /// a trail the hiker has just left.
    private(set) var isTrailDraftPresented = false

    /// True at the smallest detent, where only the search field shows. Never
    /// true in a side panel, which has the height for the hikes list whatever
    /// detent the sheet would have rested at.
    private(set) var isCompact: Bool

    /// True where the sheet's contents have the full height available to them:
    /// the largest detent, or a side panel, which is as tall as its screen
    /// asks or as its window allows.
    private(set) var isFullHeight: Bool

    /// True at the middle detent — the only one ``SheetMetrics`` learns a
    /// resting height for. A side panel rests at no detent and reports none.
    private(set) var isAtMiddleDetent: Bool

    /// Whether the sheet is up. Read only by the modifier that presents it —
    /// see `MapSheetPresenter.swift` — and never by `OpenHikesView`, which
    /// would re-run the whole map screen for it.
    ///
    /// **Down until the window's shape is known.** It used to be `@State` on
    /// the root view that started `true`, and the window is read only after
    /// the first body pass — see ``SheetLayoutReader`` — so a launch into a
    /// window that takes the side panel asked for the sheet before anything
    /// knew better. The sheet rose beside the panel and dropped again about
    /// a second later, and its hikes list, `@Query` and rows were built for
    /// nothing. Measured on an iPad Pro 13-inch simulator.
    ///
    /// Raised by the first write of ``layout``, which is the reader's first
    /// report. After that the modifier makes it follow the layout, one update
    /// behind — see there for the cards that order keeps. Written back by
    /// SwiftUI when the sheet is taken down from under it, and put back by the
    /// same modifier.
    var isSheetPresented = false

    /// Whether ``layout`` has been written yet, which is what makes a write
    /// the reader's first report.
    @ObservationIgnored private var hasReportedLayout = false

    /// Which shape the contents are drawn in. Written by ``SheetLayoutReader``,
    /// which is where the window's shape is read — a change to it is a
    /// rotation, or an iPhone Duo opening or closing. Read by `OpenHikesView`,
    /// which is why it is a published flag and not an environment value: see
    /// that file for what the environment read cost when it was in the root
    /// view's body.
    var layout: SheetLayout {
        get {
            access(keyPath: \.layout)
            return storedLayout
        }
        set {
            // Before the guard. A phone held upright starts in the shape it
            // reports, so its first report changes nothing the root view reads
            // and still puts the sheet up: the only reader woken is the
            // modifier that presents it.
            if !hasReportedLayout {
                hasReportedLayout = true
                isSheetPresented = newValue == .bottomSheet
            }
            guard newValue != storedLayout else { return }
            withMutation(keyPath: \.layout) { storedLayout = newValue }
            recomputeDetentFlags()
            // The panel went with the layout, and what its screens asked of
            // it goes too — see ``SidePanelFit/forget()``.
            if newValue != .sidePanel { panelFit.forget() }
        }
    }

    /// The full-screen gallery the sheet's photographs open in. Owned here
    /// because it lies over the screen on top of ``path``, and goes when that
    /// changes: a deleted hike's photographs go with its screens, and a shared
    /// hike's with the preview whose downloads they are.
    @ObservationIgnored let photoGallery: PhotoGallery

    /// How tall the side panel stands, which follows the screen on top of
    /// ``path`` — see ``SidePanelFit``. Owned here because the path is, and
    /// told of every change to it; read by ``MapSidePanel`` and by nothing in
    /// this type, so it is no input of any flag above.
    @ObservationIgnored let panelFit = SidePanelFit()
    /// Whether the library's list is showing *History*, and the history it
    /// shows. Here, beside the path, so it outlives the list: a rotation
    /// builds the sheet's contents again, and a list that kept the switch
    /// itself would come back as the hikes. See ``ShownHistory``.
    @ObservationIgnored let history = ShownHistory()

    /// The hosts are replaced on rotation, but their destinations keep these
    /// objects until the corresponding route is popped — and the pop's own
    /// last build of the screen is handed the one it was drawing; see
    /// ``SheetRetained``. Cache lookup must not subscribe MapSheet to a
    /// destination's interaction state.
    @ObservationIgnored private var hikeInteractions = SheetRetained<UUID, HikeDetailInteraction>()
    /// The same, for a walk summary's share card — see ``WalkShareSession``.
    @ObservationIgnored private var walkShares = SheetRetained<SheetRoute, WalkShareSession>()
    /// The same, for *Find Photos of This Hike* asked from a walk's summary.
    /// Its own, and not the hike's: a summary opened from the hike's screen
    /// has that screen under it, with a sheet of its own on the hike's flag,
    /// and one flag would have two screens present for it — see
    /// ``PhotoDiscoverySession``.
    @ObservationIgnored private var walkPhotoDiscoveries = SheetRetained<SheetRoute, PhotoDiscoverySession>()
    /// The same, for *Add Place*'s form and the camera it has open — see
    /// ``HikePlaceAdderSession``.
    @ObservationIgnored private var placeAdders = SheetRetained<SheetRoute, HikePlaceAdderSession>()
    /// The same, for what *Places Around Trail* has found and the card open
    /// on it — see ``HikePlacesAroundSearch``.
    @ObservationIgnored private var placesAroundSearches = SheetRetained<SheetRoute, HikePlacesAroundSearch>()
    /// The same, for *Places Nearby* — see ``HikePlacesNearbySession``.
    @ObservationIgnored private var placesNearbySessions = SheetRetained<SheetRoute, HikePlacesNearbySession>()
    /// The same, for *Edit Route*'s cuts — see ``RouteTrimSession``.
    @ObservationIgnored private var routeTrims = SheetRetained<SheetRoute, RouteTrimSession>()
    /// The same, for *Offline Maps*' search, order and open countries — see
    /// ``OfflineCountriesListState``.
    @ObservationIgnored private var offlineCountriesLists = SheetRetained<SheetRoute, OfflineCountriesListState>()
    /// The same, for a shared hike's preview: what it has loaded, the
    /// downloads still loading it and the import — see
    /// ``CommunityPreviewSession``.
    @ObservationIgnored private var communityPreviews = SheetRetained<SheetRoute, CommunityPreviewSession>()
    /// The same, for a queued hike's review and a queued set of photographs':
    /// what has arrived, what is struck off, a corrected title and a decision
    /// under way — see ``CommunityHikeReviewSession``.
    @ObservationIgnored private var hikeReviews = SheetRetained<SheetRoute, CommunityHikeReviewSession>()
    @ObservationIgnored private var photoReviews =
        SheetRetained<SheetRoute, CommunityReviewDecisions<CommunityPhotoContribution>>()
    /// The screens that have brought what they are about into view — see
    /// ``claimsFirstFraming(of:)``.
    @ObservationIgnored private var framedRoutes: Set<SheetRoute> = []

    func hikeInteraction(for hike: Hike) -> HikeDetailInteraction {
        hikeInteractions.value(for: hike.id) { HikeDetailInteraction() }
    }

    /// Opens a published hike's preview, from anywhere.
    ///
    /// Here rather than at the call sites because the rules it keeps belong to
    /// the sheet rather than to whatever asked, and because there are two ways
    /// in that must not disagree: the map's shared-hike pins and its line taps
    /// — see ``OpenHikesView``'s `onAppear` — and the sheet's own community
    /// rows, which reach this through ``MapSheet``'s `select(_:)`. Both are a
    /// tap on the same hike, so both can arrive at one already open.
    ///
    /// **A listing is never on the stack twice**, and that is this method's
    /// job rather than a happy accident. ``isPresentingCommunityHike(_:)`` is
    /// what a disappearing preview asks to tell a push over it from the hiker
    /// leaving, and it asks about the *listing*: a second copy of the same one
    /// answers for the copy being popped, so that screen tells the map nothing,
    /// and the two copies would be one visit — see ``communityPreview(of:)``.
    /// Guarding only the top of the stack left that a gesture away — pin A,
    /// pin B, pin A — and left `[A, A]`, where Back lands the hiker on the
    /// screen they were already looking at.
    ///
    /// The stack it leaves is ``showCommunityPreview(_:)``'s, which the
    /// Commons photographs' pins open theirs through too.
    func showCommunityHike(_ listing: CommunityListing) {
        showCommunityPreview(.communityHike(listing))
    }

    /// Opens one of the *Community* tab's previews — a shared hike's, a
    /// Commons photograph's or a group's grid — on the one rule all three
    /// keep, because each is a pin on the same map and Back has to mean the
    /// same thing over every one of them.
    ///
    /// The route already in front changes nothing. One already on the stack
    /// is popped back to rather than pushed again, because the two are the
    /// same answer to *show me this* and only one of them moves: a hiker who
    /// taps A's pin over B's preview asked to see A, and a group's pin tapped
    /// over a photograph opened from its grid comes back to the grid.
    ///
    /// A *different* preview replaces the open one, with whatever was pushed
    /// over it, rather than stacking. Tapping B over A's preview left
    /// `[A, B]`, where Back refit the map to A's route — a camera move for a
    /// screen the hiker had already left. A tap is a jump to one trail rather
    /// than a step deeper, exactly as ``MapSheet/open(_:)`` assigns for the
    /// hiker's own hikes. The one step deeper there is — a photograph opened
    /// from a group's grid — is the grid's own append, and does not come
    /// through here: see `MapSheet+CommonsPhotos.swift`.
    func showCommunityPreview(_ route: SheetRoute) {
        guard path.last != route else { return }
        // The compact detent is only tall enough for the search field, so a
        // screen pushed into it would arrive with nowhere to draw — the same
        // reason opening a recording moves the sheet. Before either branch,
        // since a preview popped back to is as unreadable down there as one
        // pushed: the hiker can have dragged the sheet down over it.
        //
        // Unconditional rather than only from compact. Opening a preview puts
        // somebody else's line on the map and frames it, and the framing aims
        // at the strip above the middle detent — so arriving at `.large`
        // means the map moved to show a route under a sheet that covers it.
        // The detent a reader chose is worth less than the thing they opened
        // the screen to look at.
        makeRoomForTheMap()
        // Built aside and assigned once — see ``path``.
        var next = path
        if let open = next.firstIndex(of: route) {
            next.removeSubrange((open + 1)...)
        } else {
            // Anything else on the stack — an owned hike, the recorder —
            // stays, and Back from the new preview lands there rather than on
            // the trail just left.
            next.removeAll { $0.isCommunityPreview }
            next.append(route)
        }
        path = next
    }

    /// Opens a published hike: the hiker's own copy of it when they have one,
    /// and the stranger's preview when they do not.
    ///
    /// `imported` is that copy, resolved by the caller rather than here,
    /// because the two doors already know it by different routes — the
    /// sheet's rows read it out of the `@Query` they are drawn from, which is
    /// the same fact that puts *Saved* on the row, and the map's pins fetch
    /// it. What the two must not do is decide *what to open* separately: a
    /// hiker who taps one trail on the map and then in the list would get two
    /// different screens for the same hike.
    ///
    /// A hike already in the library goes to the library's own screen for it.
    /// The preview is the page that asks whether to keep somebody else's
    /// hike, and for a hike already kept it offered one control — *Open in My
    /// Hikes* — which is a tap spent on the answer to the question the first
    /// tap had already asked.
    ///
    /// The selection goes with it for the reason ``MapSheet``'s own `open`
    /// sets one: it is what draws the route on the map behind the sheet, and
    /// a hike reached from a community row has to land exactly as the same
    /// hike reached from the hiker's own list does.
    func open(
        _ listing: CommunityListing,
        importedAs imported: Hike?,
        selectedHike: inout Hike?
    ) {
        guard let imported else {
            showCommunityHike(listing)
            return
        }
        // Before the push, for the reason ``showCommunityHike(_:)`` gives: the
        // compact detent is only tall enough for the search field, a map pin
        // can be tapped with the sheet dragged down over it, and selecting the
        // imported hike draws its route and frames it above the sheet.
        makeRoomForTheMap()
        selectedHike = imported
        // Assigned rather than appended, exactly as `MapSheet.open` assigns:
        // this is a jump to one trail rather than a step deeper into the
        // screen the hiker was on.
        let route = SheetRoute.hike(imported)
        guard path != [route] else { return }
        path = [route]
    }

    /// Opens the hike whose line was tapped on the map.
    ///
    /// The drawn route is always the selected hike's — see
    /// ``DisplayedRoute/forSelection(_:cache:recordingPresented:)`` — so there
    /// is no selection to make here and nothing to resolve: the tap already
    /// identified the hike by pointing at its line.
    ///
    /// Here rather than at the call site for the reason
    /// ``showCommunityHike(_:)`` is, and it answers the same two questions the
    /// same way. **The sheet moves to the middle detent**, unconditionally: at
    /// the compact detent there is only room for the search field, so a screen
    /// pushed into it arrives with nowhere to draw, and at `.large` the sheet
    /// covers the map the hiker just tapped. The detent a reader chose is
    /// worth less than the thing they opened the screen to look at.
    ///
    /// **A jump rather than a step deeper**, so the path is assigned and not
    /// appended — exactly as ``MapSheet``'s own `open(_:)` assigns for a
    /// tapped row. A tap on a line is a request to see that trail, whatever
    /// screen happened to be up.
    ///
    /// Which leaves a tap on the line of the hike already in front as a
    /// request for nothing: the detent is dealt with above, and reassigning an
    /// identical path would take a `NavigationStack` through a push it has
    /// nowhere to go.
    func showDrawnRoute(_ hike: Hike) {
        makeRoomForTheMap()
        let route = SheetRoute.hike(hike)
        guard path != [route] else { return }
        path = [route]
    }

    /// Whether `listing`'s preview is the screen the hiker is on.
    ///
    /// What an import asks before it navigates. The save itself is already
    /// authorized and finishes either way — see
    /// ``CommunityHikeView``'s `performImport` — but the trip to the saved
    /// hike belongs to the screen that asked for it, and a copy of somebody's
    /// photographs can outlast the screen by seconds. Without this, going
    /// Back and opening something else while one was running had the hiker's
    /// newer choice replaced by the older one.
    ///
    /// The top of the stack rather than membership in it, because the
    /// navigation this guards assigns the whole path: acting while another
    /// screen sits over the preview would take that screen away too.
    func isShowingCommunityHike(_ listing: CommunityListing) -> Bool {
        path.last == .communityHike(listing)
    }

    /// Whether `listing`'s preview is still *somewhere* in the sheet's stack.
    ///
    /// The other half of the question above, and the one a disappearing
    /// screen asks. SwiftUI takes a pushed-over view out of the hierarchy
    /// exactly as it takes a popped one out, and a community preview treated
    /// both as the hiker leaving: it retired its line from the map and
    /// deleted the stranger's photographs it had downloaded, while the screen
    /// itself was still on the stack with its answer intact.
    ///
    /// Membership rather than the top of the stack, because that is precisely
    /// what separates a push over this screen from this screen being popped.
    ///
    /// Which makes this an answer about the *listing* being asked by one
    /// screen, and it is only the right one because a listing cannot be on the
    /// stack twice — see ``showCommunityHike(_:)``, which is the single door
    /// every push goes through and the reason that holds.
    func isPresentingCommunityHike(_ listing: CommunityListing) -> Bool {
        path.contains(.communityHike(listing))
    }

    func walkShare(for route: SheetRoute) -> WalkShareSession {
        walkShares.value(for: route) { WalkShareSession() }
    }

    func walkPhotoDiscovery(for route: SheetRoute) -> PhotoDiscoverySession {
        walkPhotoDiscoveries.value(for: route) { PhotoDiscoverySession() }
    }

    func placeAdder(for route: SheetRoute) -> HikePlaceAdderSession {
        placeAdders.value(for: route) { HikePlaceAdderSession() }
    }

    func placesAroundSearch(for route: SheetRoute) -> HikePlacesAroundSearch {
        placesAroundSearches.value(for: route) { HikePlacesAroundSearch() }
    }

    func placesNearby(for route: SheetRoute) -> HikePlacesNearbySession {
        placesNearbySessions.value(for: route) { HikePlacesNearbySession() }
    }

    func routeTrim(for route: SheetRoute) -> RouteTrimSession {
        routeTrims.value(for: route) { RouteTrimSession() }
    }

    func offlineCountriesList(for route: SheetRoute) -> OfflineCountriesListState {
        offlineCountriesLists.value(for: route) { OfflineCountriesListState() }
    }

    /// The visit to `listing`'s preview. Keyed on the route
    /// ``isPresentingCommunityHike(_:)`` asks about, which is the listing's
    /// record name — so a listing is one visit for as long as it is on the
    /// stack, which ``showCommunityHike(_:)`` keeps to once.
    ///
    /// A pop asks once more, for the screen it is taking away: the path has
    /// lost the route by then, and a new visit handed over there made the
    /// preview slide out showing *Loading route…*. So that screen gets the
    /// visit it was drawing, ended, and the next open of the listing a new
    /// one — see ``SheetRetained``.
    func communityPreview(of listing: CommunityListing) -> CommunityPreviewSession {
        communityPreviews.value(for: .communityHike(listing)) { CommunityPreviewSession(listing: listing) }
    }

    /// The review of a queued hike, kept for as long as its route is on the
    /// stack, so the screen a turn of the phone builds in the other host goes
    /// on with the review rather than starting it over — see
    /// ``CommunityHikeReviewSession``.
    func review(of pending: CommunityPendingSubmission) -> CommunityHikeReviewSession {
        hikeReviews.value(for: .pendingSubmission(pending)) { CommunityHikeReviewSession(pending: pending) }
    }

    /// The same, for a queued set of contributed photographs, which have no
    /// title to correct.
    func review(of pending: CommunityPendingPhotos) -> CommunityReviewDecisions<CommunityPhotoContribution> {
        photoReviews.value(for: .pendingPhotos(pending)) {
            CommunityReviewDecisions(listing: pending.prospectiveListing)
        }
    }

    /// Whether this is the first time since `route` was pushed that its
    /// screen asks to bring what it is about into view: `true` once, then
    /// `false` until the route is popped.
    ///
    /// Here rather than in the screen's own `@State` for the reason the
    /// objects above are. A rotation replaces the host, and a Commons
    /// photograph's screen built again in the new one asked again, taking the
    /// camera off whatever the hiker had moved it to. See
    /// ``CommonsPhotoView``.
    func claimsFirstFraming(of route: SheetRoute) -> Bool {
        framedRoutes.insert(route).inserted
    }

    @ObservationIgnored private var storedPath: [SheetRoute] = []
    @ObservationIgnored private var storedDetent: PresentationDetent
    @ObservationIgnored private var storedLayout: SheetLayout = .bottomSheet
    /// - Parameter photoGallery: The gallery photographs open in. One that
    ///   puts nothing on screen by default, for the suites: the app's is
    ///   ``PhotoGallery/live()``.
    init(detent: PresentationDetent? = nil, photoGallery: PhotoGallery = PhotoGallery()) {
        self.photoGallery = photoGallery
        let initial = detent
            ?? (AppLaunchEnvironment.startsWithExpandedSheet ? .medium : Self.compactDetent)
        storedDetent = initial
        isCompact = initial == Self.compactDetent
        isFullHeight = initial == .large
        isAtMiddleDetent = initial == .medium
    }

    /// Drives `NavigationStack`. A binding rather than the property itself so
    /// that the path is read where the stack reads it: the stack calls the
    /// getter during its own update, which registers the dependency on the
    /// stack and not on whichever body handed it the binding.
    ///
    /// **Except while it is being made**, which is why the getter answers
    /// that one call from untracked storage. `Binding(get:set:)` calls the
    /// getter it is given as it is built, to hold the value it starts from,
    /// and this binding is first asked for inside `MapSheet`'s body — so a
    /// getter reading ``path`` there made the body that builds the sheet's
    /// navigation stack a reader of the path, and pushes ran that body again
    /// for nothing — the first after launch, in every UI test that pushes.
    /// Every call after the first is the stack's own, and tracked: that is how
    /// a path written from outside the stack reaches it.
    ///
    /// ``detentBinding`` is the opposite case and is left reading in the open
    /// on purpose; see there.
    ///
    /// **Made once and kept**, rather than built by a computed property as
    /// ``detentBinding`` is. `MapSheet`'s body hands this to the stack on every
    /// pass, and a binding built afresh is a new input each time, so any pass
    /// that happened to land in the same frame as a push — a selection
    /// changing beside it, the sheet's height animating to make room — gave
    /// the stack a second update of its path in one frame. SwiftUI says so, as
    /// "Update NavigationRequestObserver tried to update multiple times per
    /// frame" and "Update NavigationAuthority bound path tried to update
    /// multiple times per frame". Measured on the two pushes that did it:
    /// adding a published hike to the library, and opening a photo from its
    /// pin on the map. Kept, the stack sees one path per push.
    @ObservationIgnored private(set) lazy var pathBinding = makePathBinding()

    /// Builds ``pathBinding`` in a method rather than in the `lazy var`'s own
    /// initializer. `Binding(get:set:)` takes `@_inheritActorContext
    /// @isolated(any)` closures, and an initializer has no actor context to
    /// hand them, so written there they need an explicit `@MainActor` — and
    /// Swift 6.3 (Xcode 26.6, which CodeQL still builds with) crashes in IRGen
    /// converting a `@MainActor` closure to `@isolated(any)`. In a
    /// main-actor method they inherit the isolation, as ``detentBinding``'s do.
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

    /// True only while ``makePathBinding()`` is running, which is when
    /// `Binding(get:set:)` makes the one call to the getter that must not be
    /// tracked. See ``pathBinding``.
    @ObservationIgnored private var isMakingPathBinding = false

    /// Drives `.presentationDetents(_:selection:)`, which writes the detent
    /// back through it when the sheet is dragged.
    ///
    /// **Built afresh on every pass and read as it is built, on purpose** —
    /// the two things ``pathBinding`` does not do. The body that builds this
    /// one is the `.sheet` modifier's, around the whole of the sheet's
    /// content, and the read the binding makes as it is built makes that body
    /// a reader of ``detent``: a detent written from code runs it again, and
    /// the presentation is handed a binding made since. That is what moves
    /// the sheet. Made once with that read hidden, as ``pathBinding`` is, the
    /// model moved and the sheet did not — an imported hike was selected and
    /// its row never shown, because the sheet stayed at the compact detent.
    var detentBinding: Binding<PresentationDetent> {
        Binding(get: { self.detent }, set: { self.detent = $0 })
    }

    /// Puts the sheet where the map's framing expects to find it.
    ///
    /// **The one rule every camera move in this app shares.** A zoom decides
    /// what to show by measuring the map that is *not* behind the sheet — see
    /// ``MapView/Coordinator/obstructionInsets(in:)`` — and that measurement
    /// is taken against the middle detent, because the middle detent is where
    /// the sheet is about to be. Anywhere the two disagree, the hiker gets a
    /// camera move aimed at a strip of screen that is not the strip they can
    /// see: too far down and half the route is under the sheet, too far up and
    /// it is squeezed into the top third for no reason.
    ///
    /// Called by everything that asks the map to move and reaches this type —
    /// a search, a preview, an imported hike, the hike screen's *Zoom*, a
    /// walk's *Show on Map*, a photograph's.
    ///
    /// Unconditional, and that is the change rather than an oversight: this
    /// used to move only a *compact* sheet, which left `.large` — a height a
    /// reader chose, and one that covers the whole map — to swallow the thing
    /// they had just asked to be shown.
    func makeRoomForTheMap() {
        guard detent != .medium else { return }
        withAnimation { detent = .medium }
    }

    /// - Parameter kept: How many of the pushed screens are the ones that
    ///   were there before the change.
    private func pathDidChange(keeping kept: Int) {
        let stack = storedPath
        let isOnPath = { (route: SheetRoute) in stack.contains(route) }
        // A hike's screens going take *Find Photos of This Hike* with them,
        // sheet and import, which their going does not, since it writes no
        // flag back — see ``PhotoDiscoverySession/end()``. And the question
        // to Wikimedia Commons along its line, which would otherwise run on
        // for as long as the interaction is kept aside for the pop — see
        // ``HikeCommonsPhotos/end()``.
        let leftHikes = hikeInteractions.release { id in stack.contains { $0.shows(hikeID: id) } }
        for interaction in leftHikes {
            interaction.photoDiscovery.end()
            interaction.commonsPhotos.end()
        }
        walkShares.release(keeping: isOnPath)
        // A summary's own search goes as the hike's does, above.
        for discovery in walkPhotoDiscoveries.release(keeping: isOnPath) { discovery.end() }
        placeAdders.release(keeping: isOnPath)
        // Back withdraws what *Places Around Trail* still has out, which its
        // screen going does not — see ``PlacesAroundScreen``. *Places Nearby*
        // asks through the map's finder, which its screen withdraws as it
        // lets the map go.
        for search in placesAroundSearches.release(keeping: isOnPath) { search.cancel() }
        placesNearbySessions.release(keeping: isOnPath)
        offlineCountriesLists.release(keeping: isOnPath)
        // Back takes a trim's handles off the map, which its screen going
        // does not: a turn of the phone takes the screen and leaves the route.
        for trim in routeTrims.release(keeping: isOnPath) { trim.end() }
        // And a preview's downloads, which go with its route rather than with
        // its screen: a turn of the phone takes the screen away and leaves the
        // route. See ``CommunityPreviewSession``. A review's go the same way —
        // see ``CommunityReviewDecisions/end()``.
        for preview in communityPreviews.release(keeping: isOnPath) { preview.end() }
        for review in hikeReviews.release(keeping: isOnPath) { review.decisions.end() }
        for review in photoReviews.release(keeping: isOnPath) { review.end() }
        framedRoutes = framedRoutes.filter { stack.contains($0) }
        let recording = storedPath.last == .recording
        if isRecordingPresented != recording { isRecordingPresented = recording }
        let hikeID: UUID? = if case let .hike(hike)? = storedPath.last { hike.id } else { nil }
        if presentedHikeID != hikeID { presentedHikeID = hikeID }
        let drafting = storedPath.last == .trailDraft
        if isTrailDraftPresented != drafting { isTrailDraftPresented = drafting }
        let pushed = !storedPath.isEmpty
        if hasPushedScreen != pushed { hasPushedScreen = pushed }
        panelFit.show(depth: storedPath.count, keeping: kept)
    }

    /// The three coarse flags, from the detent *and* the layout.
    ///
    /// A side panel keeps the detent it would have rested at — a rotation back
    /// to portrait puts the sheet where it was — but none of the heights it
    /// describes are true of a panel, so the answers are fixed rather than
    /// read while one is on screen.
    private func recomputeDetentFlags() {
        let isPanel = storedLayout == .sidePanel
        let compact = !isPanel && storedDetent == Self.compactDetent
        if isCompact != compact { isCompact = compact }
        let full = isPanel || storedDetent == .large
        if isFullHeight != full { isFullHeight = full }
        let middle = !isPanel && storedDetent == .medium
        if isAtMiddleDetent != middle { isAtMiddleDetent = middle }
    }
}
