//
//  TrailDraftController.swift
//  OpenHikes
//
//  Whether the map is offering to make a trail, whether it is currently one
//  big drawing surface, and the one place a waypoint is put down.
//
//  A reference type for the reason ``PhotoCaptureController`` is one, and it
//  is the same geometry: the pill is on the map, the screen it opens is inside
//  the sheet's navigation stack, and the tap that adds a point arrives at
//  `MapView.Coordinator` — three places that cannot see each other. They all
//  attach here instead, and the map observes only what it draws.
//
//  ## The two pills can never both be up, and nothing enforces it
//
//  That is the point of putting the maker in the slot the camera pill already
//  occupies. ``PhotoCaptureController/refreshAvailability()`` is
//  `subject != nil && hasHostScreen`, so the camera is offered only while a
//  screen is pushed *and* that screen has attached a hike to photograph; this
//  one is offered only while **no** screen is pushed. The maker itself is a
//  pushed screen that attaches no photo subject, so opening it withdraws this
//  pill without offering the other. The exclusion falls out of the two
//  definitions rather than out of a rule either of them has to remember, which
//  is why neither of these types knows the other exists.
//
//  ## Every mutation goes through here
//
//  The map appends a waypoint and the maker's screen toggles snapping, cancels
//  and saves — and all of them land on ``TrailDraft`` through this object,
//  because this is the one that also knows the draft has to be written down
//  and that a change to the line is a question for its routing provider. A screen
//  that mutated the draft directly would leave the durable copy behind by
//  exactly one tap and the line unrouted, every time.
//
//  ## Legs are routed one at a time, and a failure is not retried by itself
//
//  Every pass takes the legs that want an answer and do not have one, marks
//  them, and hands them to **one reader of an `AsyncStream`**, which asks
//  about them in order, one at a time. Concurrently would be nineteen
//  simultaneous requests from one phone for a twenty-point trail, which is the
//  shape that earns the `429` this app has already met in the field;
//  sequentially, the second leg usually joins the download the first one
//  started — see ``OverpassTrailLegRouter``.
//
//  Anything that changes what the legs should be asked — the travel mode, the
//  switch, the maker closing — finishes the stream and cancels its reader, and
//  the next pass starts a fresh pair with the router it wants. A cancelled
//  reader's late answer is dropped by its own `Task.isCancelled` after the
//  await, which is what a generation counter used to be kept for.
//
//  A leg whose provider failed stays failed until the hiker taps *Retry*. Asking
//  again on the next tap would mean one extra request per point put down,
//  aimed at the server that has just said it is busy, and the hiker would see
//  the same sentence appear and disappear without having done anything.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

/// What the place sheet is about: the dropped pin, one of the trail's places,
/// one of its stops, or a photograph *Search this area* found.
///
/// Held by the controller because the map raises it and the sheet — a screen
/// inside the map's sheet — presents it, and neither can see the other.
nonisolated enum TrailDraftSelection: Equatable, Sendable {
    /// The pin a press and hold dropped — see
    /// ``TrailDraftController/droppedPin``, which is where it is. Not part of
    /// the trail until *Add Stop*.
    case droppedPin
    /// A Wikimedia Commons photograph, by its downloaded copy — see
    /// ``TrailDraftPhotos/photo(at:)``. Not part of the trail either; its
    /// *Add Stop* puts a stop where the camera stood.
    case photo(URL)
    case place(UUID)
    case stop(UUID)
}

/// Where a dropped pin is, and the leg the press landed on, if any — carried
/// rather than re-derived, because *the leg you aimed at* and *the leg nearest
/// now* differ where a trail doubles back.
nonisolated struct TrailDraftDroppedPinSpot: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    /// The leg under the press, by its two ends rather than by its place in
    /// the list: the pin stays on the map after its card closes, and legs are
    /// added, removed and re-routed around it in the meantime. An index would
    /// quietly come to name a different leg; ends name this one or none.
    let leg: TrailLegEnds?
    /// What the place is called, for a pin dropped on one of the map's own
    /// labels, or empty for open map — which ``TrailStopNamer`` names once it
    /// is a stop. See `MapTrailDraftFeatures.swift`.
    let name: String

    init(coordinate: CLLocationCoordinate2D, leg: TrailLegEnds?, name: String = "") {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.leg = leg
        self.name = name
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

@Observable
final class TrailDraftController {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    /// Finishing the routing stream ends the task that reads it, which would
    /// otherwise wait for a leg that can no longer come.
    nonisolated deinit { routingRequests?.finish() }

    /// The line being drawn. Handed to the map, which observes it directly, so
    /// a tap that adds a point re-renders no SwiftUI view.
    let draft: TrailDraft

    /// What OpenStreetMap says is near the line, and the pill that asks.
    ///
    /// Held here rather than beside the draft because it is not part of the
    /// drawing: nothing it holds is written down, saved or restored, and
    /// closing the maker forgets all of it. What it shares with the draft is
    /// only that three places that cannot see each other read it — see
    /// ``TrailPointFinder``.
    let finder: TrailPointFinder

    /// The Wikimedia Commons photographs of the areas searched, and the same
    /// pill's question to Commons.
    ///
    /// Held here for the reason ``finder`` is and on its terms: nothing it
    /// holds is written down or restored. What a save takes from it is handed
    /// over rather than read — see ``TrailDraftPhotos/handOff()``.
    let photos: TrailDraftPhotos

    /// What the line climbs and drops, asked for once the drawing settles.
    ///
    /// Held here for the reason the finder is, and it keeps the same bargain:
    /// nothing it holds is written down or restored, and closing the maker
    /// forgets all of it. See ``TrailDraftElevation`` for why the question
    /// waits rather than being asked per tap.
    let elevation: TrailDraftElevation

    /// The line's colours, by difficulty and by steepness, measured as the
    /// line settles and its heights land.
    ///
    /// Held here for the reason ``elevation`` is. Which of the two the map
    /// draws is the *Color By* control every hike shares — see
    /// ``TrailDraftShading``.
    let shading: TrailDraftShading

    /// What the points a hiker merely tapped are called.
    ///
    /// Held here like the two above, and unlike them what it produces *is*
    /// written down: a name is part of the drawing, so it goes through
    /// ``receiveName(_:for:)`` below rather than onto the draft directly. See
    /// ``TrailStopNamer``.
    let namer: TrailStopNamer

    /// Drawing the route with a finger: whether the map takes strokes, and
    /// the ones still being worked out. Held here like the others above, and
    /// what it produces is written down as a tap's is — see
    /// ``trace(_:)`` and ``TrailDraftTracing``.
    let tracing: TrailDraftTracing
    /// What drawn lines were found to be while a stop was under a finger,
    /// oldest first — see ``settle(_:as:)``.
    @ObservationIgnored private var tracesFoundDuringDrag: [(TrailStroke, TrailTrace)] = []

    /// The places the stop search was used to pick before, offered again
    /// before anything is typed. Kept across maker sessions and launches —
    /// see ``TrailStopRecents``.
    let recents: TrailStopRecents

    /// Whether the map should be offering to make a trail. Observed directly
    /// by ``MapView/Coordinator``, so showing or hiding the pill never
    /// re-renders a view.
    private(set) var isAvailable = false

    /// Whether the map is the maker's canvas right now: a tap means *put a
    /// point here* and means nothing else.
    ///
    /// Observed by the coordinator, which is what suspends the drawn-route and
    /// shared-line hit tests while it holds — see `MapCoordinator+RouteTap.swift`.
    /// One tap, one meaning.
    private(set) var isEditing = false

    /// One-shot requests to open the maker, read by the view that owns the
    /// sheet's navigation stack. A feed rather than a token observed with
    /// `onChange` — see ``EventFeed`` for what the token cost.
    private let openFeed = EventFeed<Void>()

    /// What the place sheet is showing, or `nil` when it is down. See
    /// ``TrailDraftSelection``.
    private(set) var selection: TrailDraftSelection?

    /// The pin a press and hold dropped, or `nil`.
    ///
    /// **Apart from the card**, as Apple Maps keeps it: closing the card
    /// leaves the pin on the map, and a tap on it opens the card again. It
    /// goes when *Remove Pin* is pressed, when *Add Stop* turns it into a
    /// stop, when another press drops one somewhere else, and when the maker
    /// closes.
    private(set) var droppedPin: TrailDraftDroppedPinSpot?

    /// Whether this maker can make a leg follow a path at all.
    ///
    /// False when this launch has no provider for the selected mode. A
    /// preview can draw freehand without pretending to ask a routing service.
    var canSnapToPaths: Bool { routers[draft.travelMode] != nil }

    /// Where the draft is kept between launches, or `nil` for a launch that
    /// remembers nothing — a preview, or a suite asking only about the pill.
    @ObservationIgnored private let store: TrailDraftStore?

    /// Each mode has its own provider and therefore its own geometry cache.
    @ObservationIgnored private let routers: [TrailTravelMode: any TrailLegRouting]
    /// The router a hiking leg is asked of, for *Edit Route*, which asks the
    /// same question of a stretch of a line — see ``RouteReroute``.
    var hikingRouter: (any TrailLegRouting)? { routers[.hiking] }
    /// Where legs waiting for an answer go, or `nil` when no reader is running.
    @ObservationIgnored private var routingRequests: AsyncStream<TrailLegEnds>.Continuation?
    /// The one reader asking about them, in order. Readable by tests, so a
    /// reader that has been cancelled can be joined before asserting that its
    /// late answer left the current line untouched — a cancelled reader ends,
    /// where a running one waits for the next leg.
    @ObservationIgnored private(set) var routingReader: Task<Void, Never>?

    /// The legs a question is currently out about, so a second pass started by
    /// the next tap does not ask about them again beside the first.
    ///
    /// Not on ``TrailDraft`` even though the leg's own
    /// ``TrailLegSnap/routing`` says almost the same thing, because the two
    /// answer different questions: that one is *what should the map draw*, and
    /// a leg can stop being drawn as routing — the hiker turned snapping off —
    /// while the request for it is still on the wire.
    @ObservationIgnored private var legsInFlight: Set<TrailLegEnds> = []

    /// Whether the sheet has any screen pushed. The inverse of what the pill
    /// is offered on; see the note above on why that is the whole exclusion.
    ///
    /// Starts `true`, like ``PhotoCaptureController``'s, so the pill is
    /// withheld until the sheet has said otherwise rather than flashing in
    /// over a launch that restored a pushed screen.
    @ObservationIgnored private var hasPushedScreen = true

    /// Asks what is at a coordinate: the stops' names and the place sheet's
    /// address. `nil` under tests, which reach no network.
    @ObservationIgnored private let geocoder: (any TrailStopNaming)?

    /// - Parameters:
    ///   - elevationSource: where the line's heights come from, or `nil` for a
    ///     launch that must not ask — a preview, or a suite, since no suite
    ///     reaches the tile server. See
    ///     ``OpenHikesModel/makeTrailElevationSource()``.
    ///   - elevationClock: what the quiet period in front of that source is
    ///     measured on, exposed for the reason ``TrailDraftElevation``'s own
    ///     parameter is.
    ///   - naming: what a tapped point is called, or `nil` for a launch that
    ///     must not ask — a preview, or a suite, for the reason
    ///     `elevationSource` is `nil` in both. See
    ///     ``OpenHikesModel/makeTrailStopNaming()``.
    ///   - ground: what the app's own squares say about a stop — a place
    ///     beside it, the path under it, its height. `nil` for the launches
    ///     `naming` is. See ``TrailStopGroundReading``.
    ///   - graph: the trail graph the hiking legs are routed over, read again
    ///     from its cache to colour the line by difficulty. `nil` grades
    ///     nothing — see ``TrailDraftShading``.
    init(
        store: TrailDraftStore? = nil,
        router: (any TrailLegRouting)? = nil,
        graph: (any TrailGraphProviding)? = nil,
        placeSource: (any TrailPointSourcing)? = nil,
        elevationSource: (any CuratedElevationSourcing)? = nil,
        elevationClock: some Clock<Duration> = ContinuousClock(),
        naming: (any TrailStopNaming)? = nil,
        ground: (any TrailStopGroundReading)? = nil,
        travelRouters: [TrailTravelMode: any TrailLegRouting] = [:],
        recents: TrailStopRecents? = nil,
        placeFilter: TrailPlaceFilter? = nil,
        photos: TrailDraftPhotos? = nil,
        tracing: TrailDraftTracing? = nil
    ) {
        self.store = store
        self.tracing = tracing ?? TrailDraftTracing()
        var providers = travelRouters
        providers[.hiking] = router
        routers = providers
        let drawing = TrailDraft()
        draft = drawing
        finder = TrailPointFinder(source: placeSource, filter: placeFilter ?? TrailPlaceFilter(defaults: nil))
        self.photos = photos ?? TrailDraftPhotos()
        elevation = TrailDraftElevation(draft: drawing, source: elevationSource, clock: elevationClock)
        shading = TrailDraftShading(draft: drawing, provider: graph)
        geocoder = naming
        namer = TrailStopNamer(source: naming, ground: ground)
        self.recents = recents ?? TrailStopRecents(defaults: nil)
        namer.onNamed { [weak self] question, name in
            self?.receiveName(name, for: question)
        }
        namer.onMeasured { [weak self] question, height in
            self?.receiveHeight(height, for: question)
        }
        finder.onFound { [weak self] places in
            self?.addPlaces(places)
        }
        elevation.onMeasured { [weak self] samples in
            self?.shading.heightsDidLand(samples)
        }
    }

    /// Reports whether the sheet has a screen pushed, which is the whole of
    /// what decides the pill.
    ///
    /// Written by ``MapSheet`` as a function of its navigation path rather
    /// than as a push event, for the reason
    /// ``PhotoCaptureController/setHostScreenPresent(_:)`` is: a pop's
    /// `onDisappear` arrives only after the animation, which would leave this
    /// pill standing over the map and answering taps for the whole of a back
    /// navigation, and an abandoned back-swipe recomputes to the same answer
    /// rather than leaving it withdrawn for good.
    func setHostScreenPresent(_ present: Bool) {
        guard hasPushedScreen != present else { return }
        hasPushedScreen = present
        refreshAvailability()
    }

    /// Reports whether the maker's screen is the one on top.
    ///
    /// Written from the sheet's path for the reason above, and it has to be:
    /// a tap landing on the map during the pop animation would put down a
    /// waypoint on a trail the hiker has just left.
    ///
    /// Opening restores whatever was left half-drawn, and asks about its legs
    /// — a restored draft comes back as points and a setting, never as
    /// resolved shapes, so the line follows the ground again a moment after it
    /// comes back rather than sitting straight until it is touched.
    ///
    /// Closing gives up on whatever is still in flight. Nothing else is owed:
    /// a point going down and the toggle moving are both written as they
    /// happen. A phase that lets a point be dragged or deleted has to write
    /// here too, or leave the disk one gesture behind.
    func setEditing(_ editing: Bool) {
        guard isEditing != editing else { return }
        isEditing = editing
        if editing {
            restoreIfNeeded()
            resolveLegs()
            // A restored draft is a line whose points this launch has never
            // asked about — and one drawn before names existed has none at
            // all. Asked on open for the reason the heights are.
            namer.nameUnnamed(in: draft.waypoints)
            // A restored draft is a line nobody has measured this launch, and
            // it is a line the hiker is looking at — so the figure is asked
            // for on open exactly as it is asked for after an edit, and
            // arrives a couple of seconds later either way.
            lineDidChange()
        } else {
            // Stop this editor's requests. The graph provider retains any
            // download another caller still owns through its waiter count.
            // The reader's own cancellation check rejects a provider's late
            // answer.
            // A finger cannot survive the screen it was on. A drag left held
            // would put the pin back where it was on the next open, which is
            // right, but the map would have been taken down mid-gesture and
            // never told to stop.
            draft.cancelDrag()
            cancelRouting()
            // Nor does a line a finger drew go on being read. One whose
            // paths were not found yet is kept as the stops it passes, so
            // the drawing reopens on the shape it was given. And the next
            // opening pans, as every opening does — see ``TrailDraftTracing``.
            giveUpOnHeldLines()
            tracing.turnOff()
            // A search in flight has no screen left to add to, and the sheet
            // it would be read on is gone. See ``TrailPointFinder/clear()``.
            finder.clear()
            // The photographs already found stay, as the places do: a hiker
            // who opens a hike over the maker and comes back finds them where
            // they were.
            photos.cancelSearch()
            selection = nil
            droppedPin = nil
            // A height question is cancelled on the way out too:
            // there is no shared download behind it and nothing else is
            // waiting for it, so a request nobody will read is a request worth
            // dropping. The next open asks again.
            forgetMeasurements()
            // Cancelled for the same reason, and with the record of what has
            // been asked — see ``TrailStopNamer/clear()``.
            namer.clear()
        }
    }

    /// Asks for the maker. Refused when the pill isn't available, so a tap
    /// that races the withdrawal above cannot push a screen from a map that
    /// has stopped offering one.
    func requestOpen() {
        guard isAvailable else { return }
        openFeed.send(())
    }

    /// The requests to open the maker made from now on, for one reader.
    func openRequests() -> AsyncStream<Void> {
        openFeed.events()
    }

    /// The same requests, yielded to a reader of several feeds as they are
    /// made — see ``EventFeed/events(into:as:)``.
    func openRequests<Merged: Sendable>(
        into continuation: AsyncStream<Merged>.Continuation,
        as request: Merged
    ) -> @Sendable () -> Void {
        openFeed.events(into: continuation) { _ in request }
    }

    /// Fills the first open field, or puts a new destination at the end — the
    /// list's *Add Stop* row, as in Apple Maps, where a new stop joins the
    /// bottom of the list to be dragged into place.
    ///
    /// Refused unless the maker is up, which is the same guard
    /// ``PhotoCaptureController/requestCamera()`` makes and for the same
    /// reason: the map's recognizer sees every tap, and the one that arrives
    /// as the screen is leaving must not be the one that changes the trail.
    ///
    /// - Parameter name: what it is called, for a point picked out of the
    ///   search sheet. Empty for a tap on the map, which ``TrailStopNamer``
    ///   describes a moment later.
    func appendWaypoint(at coordinate: CLLocationCoordinate2D, named name: String = "") {
        guard isEditing else { return }
        let bounded = Self.bounded(name)
        editLine {
            if !draft.fillOpenField(with: coordinate, named: bounded) {
                draft.append(coordinate, named: bounded)
            }
        }
    }

    /// Puts a named place into the row a hiker opened the search sheet from.
    ///
    /// The one verb the sheet has, and it covers both of the things a row can
    /// be when it is tapped: a stop that is already down — which this *moves*,
    /// keeping its place in the line — and the *Add Stop* row at the bottom,
    /// which has no point behind it and appends one. Which of the two is
    /// decided by the sheet's own ``TrailStopSearchTarget``, not here.
    ///
    /// By identity rather than by row, because a sheet is a presentation the
    /// drawing can change underneath: a leg landing while the hiker is typing
    /// does not move any point, but a stop removed from its card on the map
    /// can, and a row index captured when the sheet opened would then name the
    /// wrong stop.
    func placeWaypoint(
        _ id: UUID,
        at coordinate: CLLocationCoordinate2D,
        named name: String
    ) {
        guard isEditing,
              let index = draft.waypoints.firstIndex(where: { $0.id == id }) else { return }
        editLine { draft.place(waypointAt: index, at: coordinate, named: Self.bounded(name)) }
    }

    /// The place sheet's *Add Stop*: into an open field while there is one,
    /// into the leg the spot is on, and otherwise onto the end — see
    /// `TrailStopPlacement.swift`.
    ///
    /// - Parameters:
    ///   - leg: the leg a press landed on, by its ends. Found in the line as
    ///     it is now; a leg that has since gone is no leg.
    ///   - reach: how near a leg a place stands and is on it. `nil` for a
    ///     press, which the map judged.
    func addStop(
        at coordinate: CLLocationCoordinate2D,
        named name: String = "",
        preferringLeg leg: TrailLegEnds? = nil,
        onLineWithin reach: Double? = nil
    ) {
        guard isEditing else { return }
        let index = legIndex(of: leg)
        editLine { draft.addStop(coordinate, named: Self.bounded(name), preferringLeg: index, onLineWithin: reach) }
    }

    /// Puts a picked place into an open start or destination field.
    func fill(_ role: TrailStopRole, at coordinate: CLLocationCoordinate2D, named name: String) {
        guard isEditing else { return }
        editLine { draft.fill(role, with: coordinate, named: Self.bounded(name)) }
    }

    /// Writes what ``TrailStopNamer`` worked out a point is called, and writes
    /// the drawing down with it.
    ///
    /// Not ``commitLine()``: nothing geometric moved, so no leg wants asking
    /// about again and the climb is the number it already was — the same split
    /// marking a place makes, and for the same reason. Not guarded on
    /// ``isEditing`` either, because a name that landed as the screen closed is
    /// still true of the point it is about, and the persist below is what keeps
    /// it; the namer is cancelled on the way out anyway, so this is the race
    /// rather than the ordinary path.
    ///
    /// Refused for a stop that has moved since it was asked about: a drag
    /// keeps the point's id, and the answer is the address of the spot it
    /// left. The namer asks again about where it stands now.
    private func receiveName(_ name: String, for question: TrailStopQuestion) {
        guard let point = draft.waypoints.first(where: { $0.id == question.id }),
              TrailStopQuestion(point) == question else { return }
        draft.describe(waypointWith: question.id, as: name)
        persist()
    }

    /// The bound every name in this app is taken through where it enters — see
    /// ``HikeTitle``. A stop's name arrives from MapKit rather than from a
    /// keyboard, which is the unattended half that bound is for.
    private static func bounded(_ name: String) -> String {
        BoundedText.boundedOrEmpty(name, to: .title)
    }

    /// Takes points out of the line. What a swipe on a row does.
    func removeWaypoints(atOffsets offsets: IndexSet) {
        guard isEditing else { return }
        editLine { draft.remove(atOffsets: offsets) }
    }

    /// Puts the points in the order the route list's rows stand in after a
    /// drag — see ``TrailDraft/arrangeRows(_:)``.
    func arrangeRows(_ order: [String]) {
        guard isEditing else { return }
        editLine { draft.arrangeRows(order) }
    }

    /// Reorders the line. What VoiceOver's *Move Up* and *Move Down* commit.
    func reorderWaypoints(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard isEditing else { return }
        editLine { draft.moveWaypoints(fromOffsets: offsets, toOffset: destination) }
    }

    // MARK: - The place sheet

    /// Opens the place sheet on something, or closes it with `nil`. Closing it
    /// leaves the dropped pin where it is — see ``droppedPin``.
    func select(_ selection: TrailDraftSelection?) {
        guard isEditing || selection == nil, self.selection != selection else { return }
        if selection == .droppedPin, droppedPin == nil { return }
        // A place whose pin is hidden has nothing on the map to be about.
        if case .place = selection, !finder.filter.placesShown { return }
        // Nor a photograph whose pin is hidden, or that is no longer found.
        if case .photo(let url) = selection,
           !finder.filter.placesShown || !finder.filter.photosShown || photos.photo(at: url) == nil {
            return
        }
        self.selection = selection
    }

    /// Drops the pin at a spot and opens its card, replacing any pin already
    /// down — there is one at a time, as in Apple Maps.
    func dropPin(_ spot: TrailDraftDroppedPinSpot) {
        guard isEditing else { return }
        if droppedPin != spot { droppedPin = spot }
        select(.droppedPin)
    }

    /// Takes the dropped pin off the map — the card's *Remove Pin*, and what
    /// *Add Stop* does once the pin has become a stop.
    func removeDroppedPin() {
        if selection == .droppedPin { selection = nil }
        guard droppedPin != nil else { return }
        droppedPin = nil
    }

    /// Takes a stop off the line — the place sheet's *Remove Stop*.
    func removeStop(id: UUID) {
        guard let index = draft.waypoints.firstIndex(where: { $0.id == id }) else { return }
        removeWaypoints(atOffsets: IndexSet(integer: index))
    }

    /// Takes a place off this trail — the place sheet's *Remove*.
    func removePlace(id: UUID) {
        guard isEditing else { return }
        draft.removePlace(id: id)
        persist()
    }

    /// Draws another of the routes found for a leg — a tap on a grey line.
    func chooseRoute(_ alternative: Int, forLegAt legIndex: Int) {
        guard isEditing else { return }
        draft.chooseAlternative(alternative, forLegAt: legIndex)
        // Written down, because the choice is not re-derivable from the
        // points — see ``TrailLegChoice``. And a different shape has a
        // different climb.
        persist()
        lineDidChange()
    }

    /// The address at a coordinate, for the place sheet, or `nil` when there
    /// is none or no way to ask.
    func address(at coordinate: CLLocationCoordinate2D) async -> String? {
        await geocoder?.mapItem(at: coordinate).flatMap(TrailStopName.address(of:))
    }

    /// The same address, handed to `show` only while the task that asked
    /// still owns the card.
    ///
    /// The card is handed every spot the hiker taps and keeps its state, so
    /// the question about the last spot is cancelled while MapKit is still
    /// answering it, and its answer — or the `nil` a refused one comes back
    /// as — would land on the new spot's card. Checked on the main actor,
    /// where SwiftUI cancels, for the reason
    /// ``HikePhotoLoader/thumbnail(for:in:show:)`` gives.
    func address(at coordinate: CLLocationCoordinate2D, show: (String?) -> Void) async {
        let address = await address(at: coordinate)
        guard !Task.isCancelled else { return }
        show(address)
    }

    // MARK: - A point under a finger

    /// Takes hold of the point at `index`. Answers whether there was one.
    ///
    /// Nothing is written and nothing is asked between here and
    /// ``endDrag()``: a drag is one edit, however far the finger travels, and
    /// a store write or an Overpass request per frame would be neither. See
    /// ``TrailDraft`` for the channel the movement itself goes down.
    func beginDrag(ofWaypointAt index: Int) -> Bool {
        guard isEditing else { return false }
        return draft.beginDrag(ofWaypointAt: index)
    }

    func dragWaypoint(to coordinate: CLLocationCoordinate2D) {
        draft.moveDrag(to: coordinate)
    }

    /// Lets go. The one point in a drag where the drawing changes, the draft
    /// is written down and the two legs either side are asked about.
    ///
    /// - Returns: whether the point moved at all, so the map can tell a drag
    ///   from a press that went nowhere and answer only the first with a
    ///   haptic.
    @discardableResult func endDrag() -> Bool {
        defer { settleTracesFoundDuringDrag() }
        guard draft.endDrag() else { return false }
        commitLine()
        resolveLegs()
        return true
    }

    /// Puts the held point back and asks nothing — a cancelled gesture is not
    /// an edit.
    func cancelDrag() {
        draft.cancelDrag()
        settleTracesFoundDuringDrag()
    }

    /// Turns path-following on or off, and re-resolves what is already drawn.
    ///
    /// **Re-resolve, not discard.** Turning it off straightens the legs but
    /// keeps the points; turning it back on asks again, and the router answers
    /// the ones it has already been asked from memory, so the line comes back
    /// the way it was without a single request. That is what makes the toggle
    /// something a hiker can try rather than something they have to commit to.
    func setSnapsToPaths(_ snapping: Bool) {
        guard draft.snapsToPaths != snapping else { return }
        cancelRouting()
        draft.setSnapsToPaths(snapping)
        commitLine()
        resolveLegs()
    }

    /// Asks again about legs whose routing provider was temporarily unavailable.
    ///
    /// The only thing that does: an ordinary pass leaves a refusal alone, for
    /// the reason the file header gives.
    func retryRefusedLegs() {
        resolveLegs(retryingRefusals: true)
    }

    /// Throws the drawing away: what Cancel does, and what a completed Save
    /// does with what it has just turned into a hike.
    func discard() {
        cancelRouting()
        // A line whose paths are still being found was drawn onto the
        // drawing this empties.
        tracing.cancel()
        tracesFoundDuringDrag = []
        // A search still out would land on the emptied drawing and write its
        // places down as a new one, which the next opening would restore.
        finder.clear()
        // And the photographs go with the drawing they were found for — a
        // save has already taken any it might keep. See
        // ``TrailDraftPhotos/handOff()``.
        photos.clear()
        draft.clear()
        store?.clear()
        // The heights go with the line they were read for. Nothing else would
        // clear them: the drawing is emptied rather than edited, and an empty
        // draft is never measured, so a figure left here would be the climb of
        // a trail that has just been saved or thrown away.
        forgetMeasurements()
        // And the names go with the points they were about, for the same
        // reason: a question still out about one of them has nothing left to
        // answer.
        namer.clear()
        selection = nil
        droppedPin = nil
    }

    /// Runs one edit to the points and, only if it changed them, ends it the
    /// way every edit to the line ends: written down, measured and named
    /// again, and its new legs asked about.
    ///
    /// An edit can change nothing — a search that picks the place a stop is
    /// already at, a field that is no longer open — and ending one of those
    /// like any other threw the climb away and read the squares again to be
    /// told the same number.
    private func editLine(_ change: () -> Void) {
        let before = (draft.waypoints, draft.startIsOpen, draft.returnsToStart)
        change()
        guard (draft.waypoints, draft.startIsOpen, draft.returnsToStart) != before else { return }
        commitLine()
        resolveLegs()
    }

    /// What every edit to the **line** ends with: everything ``persist()``
    /// does, and the heights asked for again once the drawing settles.
    ///
    /// Two methods rather than one, and the split is about the climb: adding
    /// or removing places changes no geometry, so the climb is the number it
    /// already was, and asking again would take it off the screen to be told
    /// so. Every edit that moves the line goes through here; everything else
    /// goes through ``persist()``.
    private func commitLine() {
        persist()
        lineDidChange()
        // Every edit to the line, rather than only the two that add a point:
        // a restore brings back points nothing has named, a delete can leave a
        // named point in flight beside an unnamed one, and asking after all of
        // them costs nothing once each has been asked once. See
        // ``TrailStopNamer/nameUnnamed(in:)``.
        namer.nameUnnamed(in: draft.waypoints)
    }

    /// Writes the drawing down — what every edit ends with.
    private func persist() {
        guard !draft.isEmpty else {
            store?.clear()
            return
        }
        guard let store else { return }
        store.save(
            waypoints: draft.waypoints,
            places: draft.places,
            snapsToPaths: draft.snapsToPaths,
            travelMode: draft.travelMode,
            startIsOpen: draft.startIsOpen,
            chosenLegs: draft.chosenLegs,
            returnsToStart: draft.returnsToStart
        )
    }

    private func refreshAvailability() {
        let available = !hasPushedScreen
        guard isAvailable != available else { return }
        isAvailable = available
    }

}

extension TrailDraftController {
    /// Takes a line drawn on the map with a finger, and puts what it comes
    /// to on the route: its stops, and the ways drawn between them — see
    /// `TrailStroke.swift`.
    ///
    /// Refused unless the maker is up and drawing is on, for the reason
    /// ``appendWaypoint(at:named:)`` gives. The stroke's route lands like a
    /// tap's point: one edit, written down, named and measured.
    ///
    /// **The line is on the route before its paths are found**, as it was
    /// drawn (``TrailDraft/hold(_:)``), so Save, Back and a launch that never
    /// comes keep it. What it came to replaces it, joined to the route as the
    /// route is by then (``TrailDraft/settle(_:as:)``).
    func trace(_ stroke: TrailStroke) {
        guard isEditing else { return }
        let isTaken = tracing.add(stroke) { [weak self] in
            self?.tracesAlongPaths ?? false
        } deliver: { [weak self] trace in
            self?.settle(stroke, as: trace)
        }
        guard isTaken else { return }
        traceLine { draft.hold(stroke) }
    }

    /// Puts what a drawn line was found to be on the route, in place of the
    /// line as it was drawn.
    ///
    /// **Not under a finger.** A stop being dragged is named by its place in
    /// the route (``TrailWaypointDrag``), and a line settling changes which
    /// stop stands there. So an answer that lands mid-drag waits for the
    /// finger to let go.
    private func settle(_ stroke: TrailStroke, as trace: TrailTrace) {
        guard isEditing else { return }
        guard draft.drag == nil else {
            tracesFoundDuringDrag.append((stroke, trace))
            return
        }
        traceLine { draft.settle(stroke, as: trace) }
    }

    private func settleTracesFoundDuringDrag() {
        guard !tracesFoundDuringDrag.isEmpty else { return }
        let found = tracesFoundDuringDrag
        tracesFoundDuringDrag = []
        for (stroke, trace) in found { settle(stroke, as: trace) }
    }

    /// Whether a drawn line is put onto paths: on foot, over the trail
    /// graph, and only while the maker's lines follow paths at all.
    private var tracesAlongPaths: Bool {
        draft.snapsToPaths && draft.travelMode == .hiking && canSnapToPaths
    }

    /// What every change a drawn line makes to the route ends with.
    ///
    /// Not ``editLine(_:)``, which ends an edit that moved no point without
    /// a word: a line settling can leave the points it stood on and still
    /// have new legs to write down and ask about.
    private func traceLine(_ change: () -> Void) {
        change()
        commitLine()
        resolveLegs()
    }

    /// Stops reading the lines whose paths are not found yet, and keeps each
    /// as the stops it passes (``TrailDraft/settleHeldLinesAsDrawn()``).
    private func giveUpOnHeldLines() {
        tracing.cancel()
        tracesFoundDuringDrag = []
        guard !draft.heldLines.isEmpty else { return }
        draft.settleHeldLinesAsDrawn()
        // Written down and nothing more: the maker is closing, and what it
        // would measure or name is asked for when it opens again.
        persist()
    }

    /// Hands the legs that want an answer to the one reader — see the file
    /// header — starting it if none is running.
    private func resolveLegs(retryingRefusals: Bool = false) {
        guard let router = routers[draft.travelMode], isEditing else { return }
        let pending = draft.legsAwaitingRoutes(retryingRefusals: retryingRefusals)
        guard !pending.isEmpty else { return }
        // Every one of them is marked, including a leg whose question is
        // already out: an edit can take a queued leg away and the next one put
        // it back, and it comes back straight. Left unmarked, the answer
        // already on its way is refused for a leg that is not waiting, and the
        // reader skips it for the same reason — a straight line for good.
        draft.beginRouting(pending)
        let asking = pending.filter { ends in !legsInFlight.contains(ends) }
        guard !asking.isEmpty else { return }
        legsInFlight.formUnion(asking)
        let requests = routingRequests ?? startRouting(with: router)
        for ends in asking { requests.yield(ends) }
    }

    /// A fresh stream and the one task that reads it with `router`.
    private func startRouting(with router: any TrailLegRouting) -> AsyncStream<TrailLegEnds>.Continuation {
        let (stream, continuation) = AsyncStream.makeStream(of: TrailLegEnds.self)
        routingRequests = continuation
        routingReader = Task { [weak self] in
            for await ends in stream {
                guard !Task.isCancelled, let self else { return }
                // Asked only while it is still waiting: a leg an edit has
                // taken away, one the switch straightened, or one a finger
                // has since drawn over is not.
                guard draft.isAwaitingRoute(ends) else {
                    legsInFlight.remove(ends)
                    continue
                }
                let route = await router.route(ends)
                guard !Task.isCancelled else { return }
                receive(route, for: ends)
            }
        }
        return continuation
    }

    private func cancelRouting() {
        routingRequests?.finish()
        routingRequests = nil
        routingReader?.cancel()
        routingReader = nil
        legsInFlight.removeAll()
        draft.stopRouting()
    }

    func setTravelMode(_ mode: TrailTravelMode) {
        guard isEditing, draft.travelMode != mode else { return }
        cancelRouting()
        draft.setTravelMode(mode)
        commitLine()
        resolveLegs()
    }

    /// Takes one answer, whatever has happened to the drawing meanwhile.
    ///
    /// The draft decides whether the answer still applies: it is matched
    /// against the leg's two ends rather than its place in the list, so a
    /// hiker who added three more points while this was in flight still gets
    /// it, and one who turned snapping off does not. See
    /// ``TrailDraft/apply(_:to:)``.
    ///
    /// **A cancelled question has to be given back as well as released.**
    /// Cancellation is not a failure and is not drawn as one, but a leg left
    /// marked as waiting is never asked about again — ``TrailDraft/legsAwaitingRoutes(retryingRefusals:)``
    /// skips it — so it would stay dashed for the rest of the drawing.
    /// A routing edit can also cancel the reader, whose own cancellation check
    /// keeps a provider answer that arrives anyway from reaching here.
    private func receive(_ route: TrailLegRoute?, for ends: TrailLegEnds) {
        legsInFlight.remove(ends)
        // Either way the line has stopped waiting on this leg, and the climb
        // is asked for again from the moment it does. A leg given back
        // unanswered is the same news as one answered, for this purpose: the
        // drawing has settled by exactly one leg, and the debounce in front of
        // the question is what folds a run of them into one — see
        // ``TrailDraftElevation``.
        defer { lineDidChange() }
        guard let route else {
            draft.abandonRouting(of: ends)
            return
        }
        // Nothing is written down: a resolved shape is re-derivable and
        // deliberately not part of the stored draft.
        draft.apply(route, to: ends)
        // The graph under this leg's ends is on the device now, so a stop
        // at either of them that nothing could name may be on a path that
        // can.
        namer.lookAgainForTrails(in: draft.waypoints, at: ends)
    }
}

// MARK: - Loops, and where a stop would go

extension TrailDraftController {
    /// Closes the route into a loop, or opens it again: the *Back to Start*
    /// row, and *Close Loop* on a card. An edit to the line like any other —
    /// the way back is a leg, asked about and measured as the rest are.
    func setReturnsToStart(_ returns: Bool) {
        guard isEditing else { return }
        editLine { draft.setReturnsToStart(returns) }
    }

    /// Where a leg stands in the line as it is now, or `nil` for one that has
    /// gone — a dropped pin outlives the legs around it.
    func legIndex(of ends: TrailLegEnds?) -> Int? {
        ends.flatMap { ends in draft.legs.firstIndex { $0.ends == ends } }
    }

    /// The line the map draws dashed while a card that would add to the route
    /// is up: the leg *Add Stop* would draw, or the way back *Close Loop*
    /// would. Empty when no such card is up.
    var stopPreview: [RouteCoordinate] {
        guard isEditing, let selection else { return [] }
        return TrailPlaceCard(selection, in: draft, droppedPin: droppedPin, photos: photos.photos)?.previewLine ?? []
    }

    /// Writes how high a stop stands. Not written down with the drawing — see
    /// ``TrailWaypoint/heightMeters`` — and refused, like a name, for a stop
    /// that has moved since it was asked about.
    private func receiveHeight(_ height: Double, for question: TrailStopQuestion) {
        guard let point = draft.waypoints.first(where: { $0.id == question.id }),
              TrailStopQuestion(point) == question else { return }
        draft.describe(waypointWith: question.id, heightMeters: height)
    }
}

// MARK: - Measuring, editing and restoring

// An extension in the same file, so these stay private to the controller: the
// class body is at its length limit.
extension TrailDraftController {
    /// The line moved: its climb and its colours are about a trail that no
    /// longer exists, and are asked for again — see ``TrailDraftElevation``
    /// and ``TrailDraftShading``.
    private func lineDidChange() {
        elevation.drawingDidChange()
        shading.drawingDidChange()
    }

    /// Drops the climb and the colours and stops asking for them.
    private func forgetMeasurements() {
        elevation.clear()
        shading.clear()
    }

    private func restoreIfNeeded() {
        // Only into an empty draft. Leaving the maker and coming back within a
        // launch finds the line still in memory, and overwriting it with the
        // copy on disk would undo whatever was added after the last write.
        guard draft.isEmpty, let stored = store?.load(), !stored.isEmpty else { return }
        draft.replace(
            with: stored.waypoints,
            places: stored.places,
            snapsToPaths: stored.snapsToPaths,
            travelMode: stored.travelMode,
            startIsOpen: stored.startIsOpen,
            chosenLegs: stored.chosenLegs,
            returnsToStart: stored.returnsToStart
        )
    }
}

// MARK: - Places and photographs from *Search this area*

// An extension in the same file for the reason the one above is one.
extension TrailDraftController {
    /// Asks what is on the ground near the drawing: what the maker's *Search
    /// this area* pill runs. What comes back is added to the trail — see
    /// ``TrailPointFinder``.
    ///
    /// Guarded on ``isEditing`` like every mutation here: the pill is on the
    /// map, the map's controls outlive the screen they belong to by the length
    /// of a pop animation, and a search that landed after the maker closed
    /// would be places added to a drawing nobody is looking at.
    ///
    /// And, with the *Photos* chip on, what Wikimedia Commons has photographed
    /// in the same area — one tap, two questions, each to its own service and
    /// each landing on its own. See ``TrailDraftPhotos``.
    func searchNearbyPlaces() {
        guard isEditing, finder.filter.placesShown, canSearchArea else { return }
        if !finder.filter.shown.isEmpty {
            finder.search(along: draft.routeCoordinates, avoiding: draft.places)
        }
        if finder.filter.photosShown, let area = finder.searchableArea {
            photos.search(in: area)
        }
    }

    /// Whether either half of *Search this area* is out — the pill's spinner.
    var isSearchingArea: Bool { finder.isSearching || photos.isSearching }

    /// *Plan a Trail Here*, on a Commons photograph the *Community* tab found:
    /// where the camera stood becomes the destination, and the maker opens on
    /// it. See ``CommonsPhotoView``.
    ///
    /// Into whatever is half-drawn rather than over it — the user's call of
    /// 2026-10-12. An empty drawing gets a destination with its start left
    /// open, as Apple Maps' Directions does, and so does one whose destination
    /// field is still open. One that already ends somewhere ends here instead,
    /// and the old end becomes the stop before it. The point is named like a
    /// dropped pin, by its address, rather than from the file's title, for the
    /// reason the maker's own photographs are — see ``TrailPlaceCard``.
    ///
    /// The photograph goes onto the maker's map with it, so a save whose line
    /// passes it keeps it, credited — see ``TrailDraftPhotos/adopt(_:)``.
    ///
    /// Not gated on ``isAvailable``: the request comes from a pushed screen,
    /// and the push that follows replaces it.
    func plan(to photo: CommonsPhoto) {
        guard let camera = photo.pin.coordinate else { return }
        // A drawing left from an earlier launch is the one this joins, and it
        // is otherwise only read back when the screen opens — after this.
        restoreIfNeeded()
        editLine {
            if draft.slots.contains(.open(.end)) {
                draft.fill(.end, with: camera)
            } else {
                draft.append(camera)
            }
        }
        photos.adopt(photo)
        selection = nil
        openFeed.send(())
    }

    /// Whether the pill can be tapped: the map is narrow enough, nothing is
    /// out, and there is something left to ask for — a kind of place, or
    /// photographs from a launch that can ask for them.
    var canSearchArea: Bool {
        finder.searchableArea != nil && !isSearchingArea
            && (!finder.filter.shown.isEmpty || (finder.filter.photosShown && photos.isAvailable))
    }

    /// Turns the *Photos* chip on or off.
    ///
    /// Off forgets the photographs found and deletes their files, as a kind
    /// switched off takes its pins away; on brings nothing back, and the next
    /// search is what does. Kept whether or not the maker is up, like the
    /// kinds.
    func setShowsPhotos(_ shows: Bool) {
        finder.filter.setPhotosShown(shows)
        guard !shows else { return }
        photos.clear()
        if case .photo = selection { selection = nil }
    }

    /// Turns one of *Search this area*'s kinds on or off — a switch on the
    /// maker's screen.
    ///
    /// Off also takes every place of that kind off the trail, so the map
    /// matches the switch at once rather than at the next search; on brings
    /// nothing back, and the next search is what does. The choice itself is
    /// kept whether or not the maker is up — it is about every trail, not this
    /// one — but the drawing is only touched while it is, like every other
    /// mutation here.
    func setShowsPlaces(_ shows: Bool, of symbol: TrailPlaceSymbol) {
        finder.filter.setShows(shows, symbol)
        guard !shows, isEditing else { return }
        let removed = draft.removePlaces(drawnAs: symbol)
        guard !removed.isEmpty else { return }
        if case .place(let id) = selection, removed.contains(id) { selection = nil }
        persist()
    }

    /// Shows the trail's places or hides them — the switch beside *Search
    /// This Area*.
    ///
    /// Off hides rather than removes: the places stay on the drawing and on
    /// disk, so on brings every one of them back. What off does take away is
    /// everything that would act on them — a search still out, whose answer
    /// would land on pins nobody can see, and a place card about one of them.
    /// A save made while it is off attaches none of them; see
    /// ``TrailDraftSave``.
    func setPlacesShown(_ shown: Bool) {
        finder.filter.setPlacesShown(shown)
        guard !shown else { return }
        finder.clear()
        // The photographs are hidden with the places, and kept like them.
        photos.cancelSearch()
        switch selection {
        case .place, .photo: selection = nil
        default: break
        }
    }

    private func addPlaces(_ places: [TrailPlace]) {
        guard isEditing else { return }
        draft.addPlaces(places)
        persist()
    }
}
