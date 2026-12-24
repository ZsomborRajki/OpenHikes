//
//  TrailDraftController.swift
//  OpenHikes
//
//  Whether the map is offering to make a trail, whether it is being drawn on,
//  and the one place the drawing is changed.
//
//  A reference type, because the pill is on the map, the maker's screen is
//  inside the sheet and the press that drops a pin arrives at
//  `MapView.Coordinator`. All attach here.
//
//  **Every edit goes through here.** This is what writes the draft down and
//  asks for its legs: a screen that changed ``TrailDraft`` itself would leave
//  the stored copy an edit behind.
//
//  **Legs are routed one at a time**, by one reader of an `AsyncStream`.
//  Nineteen requests at once for a twenty-point trail earn a `429` from
//  Overpass, and in turn the second leg usually finds the region the first
//  one fetched. Anything that changes what the legs should be asked finishes
//  the stream and cancels its reader.
//
//  **A leg whose provider failed stays failed until the hiker taps *Retry*.**
//  Asking again on the next edit would be one more request per point against
//  a server that has just said it is busy.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

/// What the place sheet is about. Held by the controller because the map raises
/// it and a screen inside the sheet presents it.
nonisolated enum TrailDraftSelection: Equatable, Sendable {
    /// The pin a press and hold dropped, at
    /// ``TrailDraftController/droppedPin``. Not part of the trail until *Add
    /// Stop*.
    case droppedPin
    /// A Wikimedia Commons photograph, by its downloaded copy
    /// (``TrailDraftPhotos/photo(at:)``). Its *Add Stop* puts a stop where the
    /// camera stood.
    case photo(URL)
    case place(UUID)
    case stop(UUID)
}

/// Where a dropped pin is, and the leg the press landed on, if any. Carried,
/// because the leg aimed at and the leg nearest now differ where a trail
/// doubles back.
nonisolated struct TrailDraftDroppedPinSpot: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    /// By its two ends and not its index: the pin outlives its card, and legs
    /// come and go around it meanwhile. An index would come to name a different
    /// leg.
    let leg: TrailLegEnds?
    /// What the place is called, for a pin dropped on one of the map's own
    /// labels (`MapTrailDraftFeatures.swift`). Empty for open map, which
    /// ``TrailStopNamer`` names once it is a stop.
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
    /// Non-isolated, so that releasing the last reference never requires the
    /// main actor. Finishing the stream ends the task that reads it.
    nonisolated deinit { routingRequests?.finish() }

    /// The line being drawn. The map observes it directly.
    let draft: TrailDraft

    /// What OpenStreetMap says is near the line, and the pill that asks. Not
    /// part of the drawing: nothing it holds is written down, and closing the
    /// maker forgets it.
    let finder: TrailPointFinder

    /// The Wikimedia Commons photographs of the areas searched, on ``finder``'s
    /// terms. A save is handed what it takes (``TrailDraftPhotos/handOff()``).
    let photos: TrailDraftPhotos

    /// What the line climbs and drops, asked for once the drawing settles.
    /// Never written down.
    let elevation: TrailDraftElevation

    /// The line's colors, by difficulty and by steepness, measured as the line
    /// settles and its heights land.
    let shading: TrailDraftShading

    /// What the points nobody named are called. A name is part of the drawing,
    /// so it goes through ``receiveName(_:for:)`` to be written down.
    let namer: TrailStopNamer

    /// Drawing the route with a finger: whether the map takes strokes, and what
    /// finds their paths. See ``trace(_:)``.
    let tracing: TrailDraftTracing

    /// The places the stop search was used to pick before. Kept across
    /// launches.
    let recents: TrailStopRecents

    /// Whether the map should be offering to make a trail.
    /// ``MapView/Coordinator`` observes it, so the pill never re-renders a
    /// view.
    private(set) var isAvailable = false

    /// Whether the map is the maker's canvas right now. While it is, the
    /// coordinator leaves drawn routes and shared lines alone
    /// (`MapCoordinator+RouteTap.swift`).
    private(set) var isEditing = false

    /// One-shot requests to open the maker, for the view that owns the sheet's
    /// navigation stack.
    private let openFeed = EventFeed<Void>()

    /// What the place sheet is showing, or `nil` when it is down.
    private(set) var selection: TrailDraftSelection?

    /// The pin a press and hold dropped, or `nil`. **Apart from the card**, as
    /// in Apple Maps: closing the card leaves the pin, and a tap on it opens
    /// the card again.
    private(set) var droppedPin: TrailDraftDroppedPinSpot?

    /// Whether this maker can make a leg follow a path at all: false when this
    /// launch has no provider for the selected mode.
    var canSnapToPaths: Bool { routers[draft.travelMode] != nil }

    /// Where the draft is kept between launches, or `nil` for a launch that
    /// remembers nothing.
    @ObservationIgnored private let store: TrailDraftStore?

    /// Each mode has its own provider, and so its own cache.
    @ObservationIgnored private let routers: [TrailTravelMode: any TrailLegRouting]
    /// The router a hiking leg is asked of, for *Edit Route*
    /// (``RouteReroute``).
    var hikingRouter: (any TrailLegRouting)? { routers[.hiking] }
    /// Where legs waiting for an answer go, or `nil` when no reader is running.
    @ObservationIgnored private var routingRequests: AsyncStream<TrailLegEnds>.Continuation?
    /// The one reader asking about them, in order.
    @ObservationIgnored private(set) var routingReader: Task<Void, Never>?

    /// The legs a question is out about, so that a second pass does not ask
    /// again.
    ///
    /// Not the same as ``TrailLegSnap/routing``, which is what the map draws: a
    /// leg can stop being drawn as routing while its request is still out.
    @ObservationIgnored private var legsInFlight: Set<TrailLegEnds> = []

    /// How often areas have opened, to tell an answer asked for before one did.
    @ObservationIgnored private var downloadOpenings = 0
    /// The router being asked which legs an area came down over. Readable for
    /// the suite that waits for it.
    @ObservationIgnored private(set) var outdatedCheck: Task<Void, Never>?

    /// Whether the sheet has any screen pushed. Starts `true`, so the pill does
    /// not flash in over a launch that restored a pushed screen.
    @ObservationIgnored private var hasPushedScreen = true

    /// Asks what is at a coordinate, for the stops' names and the place sheet's
    /// address. `nil` under tests, which reach no network.
    @ObservationIgnored private let geocoder: (any TrailStopNaming)?

    /// A launch that must not ask, a preview or a suite, leaves a source `nil`.
    ///
    /// - Parameter elevationSource: where the line's heights come from.
    /// - Parameter elevationClock: what ``TrailDraftElevation`` measures its
    ///   quiet period on.
    /// - Parameter naming: what a point is called.
    /// - Parameter ground: what the app's own squares say about a stop.
    /// - Parameter graph: the trail graph read again to color the line by
    ///   difficulty. `nil` grades nothing.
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

    /// Reports whether the sheet has a screen pushed, which alone decides the
    /// pill. The camera pill in the same slot is up only while one is
    /// (`MapTrailDraftControls.swift`).
    ///
    /// Written by ``MapSheet`` from its navigation path. A pop's `onDisappear`
    /// comes only after the animation, and would leave this pill answering taps
    /// for the length of it.
    func setHostScreenPresent(_ present: Bool) {
        guard hasPushedScreen != present else { return }
        hasPushedScreen = present
        refreshAvailability()
    }

    /// Reports whether the maker's screen is the one on top. Written from the
    /// sheet's path too: a press during the pop's animation would drop a pin on
    /// a trail the hiker has just left.
    ///
    /// Opening restores what was left half-drawn and asks about its legs, which
    /// are not stored. Closing gives up what is in flight. Nothing else is
    /// owed, because every edit is written as it happens.
    func setEditing(_ editing: Bool) {
        guard isEditing != editing else { return }
        isEditing = editing
        if editing {
            restoreIfNeeded()
            resolveLegs()
            // An area can have come down since the maker closed.
            askAgainWhereOutdated()
            // A restored draft can hold points this launch has never asked
            // about.
            namer.nameUnnamed(in: draft.waypoints)
            // Nor has this launch measured its line.
            lineDidChange()
        } else {
            // A drag cannot outlive its screen, and the reader's own check
            // drops a provider's late answer.
            draft.cancelDrag()
            cancelRouting()
            // A line whose paths are not found yet is kept as the stops it
            // passes, so the drawing reopens on its shape. Drawing goes off,
            // because every opening pans.
            giveUpOnHeldLines()
            tracing.turnOff()
            // A search in flight has no screen left to add to.
            finder.clear()
            // The photographs already found stay: a hiker who opens a hike over
            // the maker and comes back finds them.
            photos.cancelSearch()
            selection = nil
            droppedPin = nil
            // Nothing else is waiting for the heights. The next open asks
            // again.
            forgetMeasurements()
            // With the record of what has been asked. See
            // ``TrailStopNamer/clear()``.
            namer.clear()
        }
    }

    /// Asks for the maker. Refused when the pill isn't available, so a tap that
    /// races its withdrawal pushes nothing.
    func requestOpen() {
        guard isAvailable else { return }
        openFeed.send(())
    }

    /// The requests to open the maker made from now on, for one reader.
    func openRequests() -> AsyncStream<Void> {
        openFeed.events()
    }

    /// The same requests, yielded to a reader of several feeds.
    func openRequests<Merged: Sendable>(
        into continuation: AsyncStream<Merged>.Continuation,
        as request: Merged
    ) -> @Sendable () -> Void {
        openFeed.events(into: continuation) { _ in request }
    }

    /// Fills the first open field, or puts a new destination at the end: the
    /// list's *Add Stop* row, as in Apple Maps.
    ///
    /// Refused unless the maker is up: a pick that arrives as the screen is
    /// leaving must not change the trail.
    ///
    /// - Parameter name: empty for a spot nothing has named, which
    ///   ``TrailStopNamer`` describes a moment later.
    func appendWaypoint(at coordinate: CLLocationCoordinate2D, named name: String = "") {
        guard isEditing else { return }
        let bounded = Self.bounded(name)
        editLine {
            if !draft.fillOpenField(with: coordinate, named: bounded) {
                draft.append(coordinate, named: bounded)
            }
        }
    }

    /// Moves a stop to the place picked in the search sheet its row opened.
    ///
    /// By identity, because the drawing can change under the sheet: a stop
    /// removed from its card on the map would leave a row index naming another.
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
    /// into the leg the spot is on, and otherwise onto the end
    /// (`TrailStopPlacement.swift`).
    ///
    /// - Parameter leg: the leg a press landed on. One that has since gone is
    ///   no leg.
    /// - Parameter reach: how near a leg a place must stand to be on it. `nil`
    ///   for a press, which the map judged.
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
    /// Not ``commitLine()``, because nothing geometric moved. Not guarded on
    /// ``isEditing``: a name that lands as the screen closes is still true.
    /// Refused for a stop that has moved since, because a drag keeps the
    /// point's id and the answer is about the spot it left.
    private func receiveName(_ name: String, for question: TrailStopQuestion) {
        guard let point = draft.waypoints.first(where: { $0.id == question.id }),
              TrailStopQuestion(point) == question else { return }
        draft.describe(waypointWith: question.id, as: name)
        persist()
    }

    /// The bound every hike's name is held to (``HikeTitle``). A stop's comes
    /// from MapKit, unattended.
    private static func bounded(_ name: String) -> String {
        BoundedText.boundedOrEmpty(name, to: .title)
    }

    /// Puts the points in the order the list's rows stand in after a drag
    /// or one of VoiceOver's steps.
    func arrangeRows(_ order: [String]) {
        guard isEditing else { return }
        editLine { draft.arrangeRows(order) }
    }

    // MARK: - The place sheet

    /// Opens the place sheet on something, or closes it with `nil`, which
    /// leaves the dropped pin where it is.
    func select(_ selection: TrailDraftSelection?) {
        guard isEditing || selection == nil, self.selection != selection else { return }
        if selection == .droppedPin, droppedPin == nil { return }
        // A place whose pin is hidden has nothing on the map to be about.
        if case .place = selection, !finder.filter.placesShown { return }
        // Nor has a photograph whose pin is hidden, or that is no longer found.
        if case .photo(let url) = selection,
           !finder.filter.placesShown || !finder.filter.photosShown || photos.photo(at: url) == nil {
            return
        }
        self.selection = selection
    }

    /// Drops the pin at a spot and opens its card, replacing any pin already
    /// down.
    func dropPin(_ spot: TrailDraftDroppedPinSpot) {
        guard isEditing else { return }
        droppedPin = spot
        select(.droppedPin)
    }

    /// Takes the dropped pin off the map: *Remove Pin*, and what *Add Stop*
    /// does once the pin is a stop.
    func removeDroppedPin() {
        if selection == .droppedPin { selection = nil }
        droppedPin = nil
    }

    /// Takes a stop off the line.
    func removeStop(id: UUID) {
        guard isEditing, let index = draft.waypoints.firstIndex(where: { $0.id == id }) else { return }
        editLine { draft.remove(atOffsets: IndexSet(integer: index)) }
    }

    /// Takes a place off this trail.
    func removePlace(id: UUID) {
        guard isEditing else { return }
        draft.removePlace(id: id)
        persist()
    }

    /// Draws another of the routes found for a leg: a tap on a grey line.
    /// Answers whether the leg still had it.
    @discardableResult func chooseRoute(_ alternative: Int, forLegAt legIndex: Int) -> Bool {
        guard isEditing, draft.chooseAlternative(alternative, forLegAt: legIndex) else { return false }
        // Written down, because the router cannot work the choice out again.
        // And a different shape has a different climb.
        persist()
        lineDidChange()
        return true
    }

    /// The address at a coordinate, or `nil` when there is none or no way to
    /// ask.
    func address(at coordinate: CLLocationCoordinate2D) async -> String? {
        await geocoder?.mapItem(at: coordinate).flatMap(TrailStopName.address(of:))
    }

    /// The same address, handed to `show` only while the task that asked still
    /// owns the card. The card keeps its state from spot to spot, so a late
    /// answer would land on the next one. Checked on the main actor, where
    /// SwiftUI cancels.
    func address(at coordinate: CLLocationCoordinate2D, show: (String?) -> Void) async {
        let address = await address(at: coordinate)
        guard !Task.isCancelled else { return }
        show(address)
    }

    // MARK: - A point under a finger

    /// Takes hold of the point at `index`. Answers whether there was one.
    /// Nothing is written or asked until ``endDrag()``: a drag is one edit,
    /// however far the finger goes.
    func beginDrag(ofWaypointAt index: Int) -> Bool {
        guard isEditing else { return false }
        return draft.beginDrag(ofWaypointAt: index)
    }

    func dragWaypoint(to coordinate: CLLocationCoordinate2D) {
        draft.moveDrag(to: coordinate)
    }

    /// Lets go: the one point in a drag where the draft is written down and the
    /// legs either side are asked about. Returns whether the point moved, so
    /// that the map gives a haptic only for a drag.
    @discardableResult func endDrag() -> Bool {
        defer { settleFoundLines() }
        guard draft.endDrag() else { return false }
        commitLine()
        resolveLegs()
        return true
    }

    /// Puts the held point back and asks nothing.
    func cancelDrag() {
        draft.cancelDrag()
        settleFoundLines()
    }

    /// Turns path-following on or off, and re-resolves what is already drawn.
    /// The points and choices stay, and the router answers from memory, so the
    /// switch can be tried without losing the line.
    func setSnapsToPaths(_ snapping: Bool) {
        guard draft.snapsToPaths != snapping else { return }
        cancelRouting()
        draft.setSnapsToPaths(snapping)
        readFoundLinesAgain()
        commitLine()
        resolveLegs()
    }

    /// Asks again about the legs whose provider failed. The only thing that
    /// does: see the file header.
    func retryRefusedLegs() {
        resolveLegs(retryingRefusals: true)
    }

    /// Throws the drawing away: what Cancel does, and a completed Save.
    func discard() {
        cancelRouting()
        // A line whose paths are still being found was drawn onto the drawing
        // this empties.
        tracing.cancel()
        // A search still out would land on the emptied drawing and write its
        // places down as a new one, which the next opening would restore.
        finder.clear()
        // A save has already taken the photographs it might keep
        // (``TrailDraftPhotos/handOff()``).
        photos.clear()
        draft.clear()
        store?.clear()
        // Nothing else would clear the heights: an empty draft is never
        // measured, so they would stay as the climb of a trail that is gone.
        forgetMeasurements()
        // Nor has a question about a point's name anything left to answer.
        namer.clear()
        selection = nil
        droppedPin = nil
    }

    /// Runs one edit to the points and, only if it changed them, ends it as
    /// every edit to the line ends. One that changed nothing, such as picking
    /// the place a stop is already at, would otherwise throw the climb away to
    /// be told the same number.
    private func editLine(_ change: () -> Void) {
        let before = (draft.waypoints, draft.startIsOpen, draft.returnsToStart)
        change()
        guard (draft.waypoints, draft.startIsOpen, draft.returnsToStart) != before else { return }
        commitLine()
        resolveLegs()
    }

    /// What every edit to the **line** ends with. An edit to the places alone
    /// ends in ``persist()``: the climb is still the number it was.
    private func commitLine() {
        persist()
        lineDidChange()
        // After every edit, not only one that adds a point: a restore brings
        // back points nothing has named. Each is asked about once.
        namer.nameUnnamed(in: draft.waypoints)
    }

    /// Writes the drawing down.
    private func persist() {
        guard !draft.isEmpty else {
            store?.clear()
            return
        }
        store?.save(draft.stored)
    }

    private func refreshAvailability() {
        isAvailable = !hasPushedScreen
    }

}

extension TrailDraftController {
    /// Takes a line drawn on the map with a finger, and puts what it comes to
    /// on the route: its stops, and the ways drawn between them.
    ///
    /// **The line is on the route before its paths are found**, as it was drawn
    /// (``TrailDraft/hold(_:)``), so Save, Back and the end of the launch keep
    /// it. What it came to then replaces it, joined to the route as the route
    /// is by then (``TrailDraft/settleFoundLines()``).
    func trace(_ stroke: TrailStroke) {
        guard isEditing, tracing.isOn, stroke.isALine else { return }
        traceLine { draft.hold(stroke) }
        tracing.readHeldLines(of: self)
    }

    /// Takes what a held line was found to be.
    ///
    /// **Not onto the route under a finger.** A stop being dragged is named by
    /// its place in the route (``TrailWaypointDrag``), and a line settling
    /// changes which stop stands there, so the answer waits until the finger
    /// lets go.
    func receive(_ trace: TrailTrace, forLine id: TrailHeldLine.ID) {
        draft.receive(trace, forLine: id)
        settleFoundLines()
    }

    private func settleFoundLines() {
        guard draft.drag == nil, draft.heldLines.contains(where: { $0.found != nil }) else { return }
        traceLine { draft.settleFoundLines() }
    }

    /// Reads a line again whose answer was waiting for a finger to let go as
    /// the mode or the switch it was read under changed.
    private func readFoundLinesAgain() {
        draft.forgetFoundLines()
        tracing.readHeldLines(of: self)
    }

    /// Whether a drawn line is put onto paths: on foot, over the trail graph,
    /// and only while *Follow Paths* is on.
    var tracesAlongPaths: Bool {
        draft.snapsToPaths && draft.travelMode == .hiking && canSnapToPaths
    }

    /// What every change a drawn line makes to the route ends with. Not
    /// ``editLine(_:)``: a line can settle with its points where they were and
    /// still have new legs to write down and ask about.
    private func traceLine(_ change: () -> Void) {
        change()
        commitLine()
        resolveLegs()
    }

    /// Stops reading the lines whose paths are not found yet, and keeps each as
    /// the stops it passes (``TrailDraft/settleHeldLinesAsDrawn()``).
    private func giveUpOnHeldLines() {
        tracing.cancel()
        guard !draft.heldLines.isEmpty else { return }
        draft.settleHeldLinesAsDrawn()
        // And nothing more: the maker is closing, and the next opening measures
        // and names it.
        persist()
    }

    /// Hands the legs that want an answer to the one reader, starting it if
    /// none is running.
    private func resolveLegs(retryingRefusals: Bool = false) {
        guard let router = routers[draft.travelMode], isEditing else { return }
        let pending = draft.legsAwaitingRoutes(retryingRefusals: retryingRefusals)
        guard !pending.isEmpty else { return }
        // All of them are marked, one whose question is already out included:
        // an edit can take a queued leg away and the next put it back,
        // straight. Unmarked, it would be refused its answer and stay straight
        // for good.
        draft.beginRouting(pending)
        let asking = pending.filter { ends in !legsInFlight.contains(ends) }
        guard !asking.isEmpty else { return }
        legsInFlight.formUnion(asking)
        let requests = routingRequests ?? startRouting(with: router)
        for ends in asking { requests.yield(ends) }
    }

    /// Areas have opened. A closed maker looks at its legs as it opens.
    func downloadsDidChange() {
        downloadOpenings += 1
        askAgainWhereOutdated()
    }

    /// Asks again about the legs with no mapped path that an area has come
    /// down over since they were answered. No edit does.
    ///
    /// The router says which, and the others are left alone: an answer it no
    /// longer keeps would go to Overpass and Apple Maps again for nothing.
    private func askAgainWhereOutdated() {
        let unmapped = draft.legsWithNoPath
        guard isEditing, !unmapped.isEmpty, let router = routers[draft.travelMode] else { return }
        outdatedCheck?.cancel()
        outdatedCheck = Task { [weak self] in
            let outdated = await router.outdated(among: unmapped)
            // A leg put back in a closed maker is asked about as it next opens,
            // though the area can have gone by then.
            guard let self, !Task.isCancelled, !outdated.isEmpty else { return }
            draft.reopen(outdated)
            resolveLegs()
        }
    }

    /// A fresh stream and the one task that reads it with `router`.
    private func startRouting(with router: any TrailLegRouting) -> AsyncStream<TrailLegEnds>.Continuation {
        let (stream, continuation) = AsyncStream.makeStream(of: TrailLegEnds.self)
        routingRequests = continuation
        routingReader = Task { [weak self] in
            for await ends in stream {
                guard !Task.isCancelled, let self else { return }
                // Not one that an edit has taken away since, the switch
                // straightened or a finger drew over.
                guard draft.isAwaitingRoute(ends) else {
                    legsInFlight.remove(ends)
                    continue
                }
                let openings = downloadOpenings
                let route = await router.route(ends)
                guard !Task.isCancelled else { return }
                receive(route, for: ends)
                if downloadOpenings != openings { askAgainWhereOutdated() }
            }
        }
        return continuation
    }

    private func cancelRouting() {
        outdatedCheck?.cancel()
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
        readFoundLinesAgain()
        commitLine()
        resolveLegs()
    }

    /// Takes one answer, if the draft still wants it
    /// (``TrailDraft/apply(_:to:)``).
    ///
    /// **A cancelled question is given back as well as released.** A leg left
    /// marked as waiting is never asked about again, and would stay dashed for
    /// the rest of the drawing.
    private func receive(_ route: TrailLegRoute?, for ends: TrailLegEnds) {
        legsInFlight.remove(ends)
        // Answered or given back, the line has settled by one leg. The quiet
        // period in ``TrailDraftElevation`` makes a run of these one question.
        defer { lineDidChange() }
        guard let route else {
            draft.abandonRouting(of: ends)
            return
        }
        // Not written down: the router can answer it again.
        draft.apply(route, to: ends)
        // The graph under this leg's ends is on the device now, so a stop that
        // nothing could name may be on a path that can.
        namer.lookAgainForTrails(in: draft.waypoints, at: ends)
    }
}

// MARK: - Loops, and where a stop would go

extension TrailDraftController {
    /// Closes the route into a loop, or opens it again: the *Back to Start*
    /// row, and *Close Loop* on a card.
    func setReturnsToStart(_ returns: Bool) {
        guard isEditing else { return }
        editLine { draft.setReturnsToStart(returns) }
    }

    /// Where a leg stands in the line now, or `nil` for one that has gone.
    func legIndex(of ends: TrailLegEnds?) -> Int? {
        ends.flatMap { ends in draft.legs.firstIndex { $0.ends == ends } }
    }

    /// The line the map draws dashed while a card that would add to the route
    /// is up: the leg *Add Stop* or *Close Loop* would draw.
    var stopPreview: [RouteCoordinate] {
        guard isEditing, let selection else { return [] }
        return TrailPlaceCard(selection, in: draft, droppedPin: droppedPin, photos: photos.photos)?.previewLine ?? []
    }

    /// Writes how high a stop stands. Not written down with the drawing, and
    /// refused, like a name, for a stop that has moved since.
    private func receiveHeight(_ height: Double, for question: TrailStopQuestion) {
        guard let point = draft.waypoints.first(where: { $0.id == question.id }),
              TrailStopQuestion(point) == question else { return }
        draft.describe(waypointWith: question.id, heightMeters: height)
    }
}

// MARK: - Measuring, editing and restoring

// An extension in the same file, so these stay private: the class body is at
// its length limit.
extension TrailDraftController {
    /// The line moved, so its climb and its colors are about one that is gone,
    /// and are asked for again.
    private func lineDidChange() {
        elevation.drawingDidChange()
        shading.drawingDidChange()
    }

    /// Drops the climb and the colors and stops asking for them.
    private func forgetMeasurements() {
        elevation.clear()
        shading.clear()
    }

    private func restoreIfNeeded() {
        // Only into an empty draft: coming back within a launch finds the line
        // in memory, and the copy on disk must not replace it.
        guard draft.isEmpty, let stored = store?.load(), !stored.isEmpty else { return }
        draft.replace(with: stored)
    }
}

// MARK: - Places and photographs from *Search this area*

// In the same file for the reason above.
extension TrailDraftController {
    /// Asks what is on the ground near the drawing, and with the *Photos* chip
    /// on, what Wikimedia Commons has photographed there. The two land
    /// separately.
    ///
    /// Guarded on ``isEditing``: the map's controls outlive the maker's screen
    /// by a pop's animation.
    func searchNearbyPlaces() {
        guard isEditing, finder.filter.placesShown, canSearchArea else { return }
        if !finder.filter.shown.isEmpty {
            // Without their elements, so that the finder goes by distance
            // alone, as ``TrailDraft/addPlaces(_:)`` does. A place offered here
            // and refused there would be a tap that adds and says nothing.
            let marked = draft.places.map { TrailPlace(coordinate: $0.clCoordinate) }
            finder.search(along: draft.routeCoordinates, avoiding: marked)
        }
        if finder.filter.photosShown, let area = finder.searchableArea {
            photos.search(in: area)
        }
    }

    /// Whether either half of *Search this area* is out: the pill's spinner.
    var isSearchingArea: Bool { finder.isSearching || photos.isSearching }

    /// *Plan a Trail Here*, on a Commons photograph the *Community* tab found:
    /// the maker opens with the spot the camera stood on as the destination.
    ///
    /// Into whatever is half-drawn, never over it, by the owner's decision: it
    /// fills an open destination, and otherwise becomes the new end. The
    /// photograph goes onto the maker's map with it, so a save whose line
    /// passes it keeps it (``TrailDraftPhotos/adopt(_:)``).
    ///
    /// Not gated on ``isAvailable``: the request comes from a pushed screen,
    /// which the push that follows replaces.
    func plan(to photo: CommonsPhoto) {
        guard let camera = photo.pin.coordinate else { return }
        // A drawing left from an earlier launch is the one this joins, and it
        // is otherwise read back only when the screen opens.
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
    /// out, and there is something left to ask for.
    var canSearchArea: Bool {
        finder.searchableArea != nil && !isSearchingArea
            && (!finder.filter.shown.isEmpty || (finder.filter.photosShown && photos.isAvailable))
    }

    /// Turns the *Photos* chip on or off. Off forgets the photographs found and
    /// deletes their files; on brings nothing back until the next search. Kept
    /// whether or not the maker is up.
    func setShowsPhotos(_ shows: Bool) {
        finder.filter.setPhotosShown(shows)
        guard !shows else { return }
        photos.clear()
        if case .photo = selection { selection = nil }
    }

    /// Turns one of *Search this area*'s kinds on or off.
    ///
    /// Off also takes every place of that kind off the trail, so the map
    /// matches the switch at once; on brings nothing back until the next
    /// search. The choice is kept whether or not the maker is up, but the
    /// drawing is touched only while it is.
    func setShowsPlaces(_ shows: Bool, of symbol: TrailPlaceSymbol) {
        finder.filter.setShows(shows, symbol)
        guard !shows, isEditing else { return }
        let removed = draft.removePlaces(drawnAs: symbol)
        guard !removed.isEmpty else { return }
        if case .place(let id) = selection, removed.contains(id) { selection = nil }
        persist()
    }

    /// Shows the trail's places or hides them.
    ///
    /// Off hides and does not remove, so on brings every one back. It does end
    /// what would act on them: a search still out, and a card about one. A save
    /// made while it is off attaches none of them (``TrailDraftSave``).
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
