//
//  TrailDraft.swift
//  OpenHikes
//
//  The trail being drawn, until Save turns it into an ordinary ``Hike``
//  (``TrailDraftSave``). ``waypoints`` is what the hiker put down and ``legs``
//  is what runs between them: the line on the map, the length and the saved
//  route are all read off the legs.
//
//  **This type routes nothing**: ``TrailDraftController`` does. A new leg is
//  born straight and freehand, and is marked ``TrailLegSnap/routing`` in the
//  turn it is asked about, so a draft with no router draws no dashed line.
//
//  **A pin being dragged is not published through ``waypoints``.** It moves
//  at display rate, and every reader of a published array would run a body
//  pass per frame. It goes on ``drag``, untracked, with ``dragRevision``
//  beside it: the map reads the pair, the sheet reads neither, and
//  ``waypoints`` changes once, when the finger lifts.
//

import Algorithms
import CoreLocation
import Foundation
import Observation
import OpenHikesData

@Observable
final class TrailDraft {
    /// ``TrailPlaceOrder/rows(_:along:)`` outside a test.
    typealias Rank = @concurrent @Sendable ([TrailPlace], [TrailLeg]) async -> [TrailPlaceRow]

    init(rank: @escaping Rank = TrailPlaceOrder.rows) {
        self.rank = rank
    }

    private(set) var waypoints: [TrailWaypoint] = []

    /// One leg per point after the first, in the same order, and for a loop one
    /// more, from the last point back to the first.
    private(set) var legs: [TrailLeg] = []

    /// Whether legs follow mapped paths.
    private(set) var snapsToPaths = true
    private(set) var travelMode: TrailTravelMode = .hiking

    /// Whether the one point in a one-point draft is the **destination**, with
    /// the start still open. False at any other count, where a row's place in
    /// the list says its role.
    private(set) var startIsOpen = false

    /// Whether a last leg goes from the last point back to the first. A fact
    /// about the route, never a second point on top of the first, so a loop
    /// stays closed while points are added before the way back.
    private(set) var returnsToStart = false

    /// How far along the line each waypoint is, and last, for a loop, the
    /// length of the whole. Stored, because rows that each measured from the
    /// start would cost the square of the number of points.
    private(set) var distancesAlongLine: [Double] = []

    /// In the order they were marked. A screen draws ``placeRows``.
    private(set) var places: [TrailPlace] = []

    /// The same places in the order they are met walking the line. Worked out
    /// off the main actor by ``rankPlaces()``, so it lands a moment after the
    /// edit.
    private(set) var placeRows: [TrailPlaceRow] = []

    @ObservationIgnored private var ranking: Task<Void, Never>?
    @ObservationIgnored private let rank: Rank

    /// **Untracked, deliberately**: see the file header.
    @ObservationIgnored private(set) var drag: TrailWaypointDrag?

    /// Bumped whenever ``drag`` changes, for the map to observe. No SwiftUI
    /// body may read it.
    private(set) var dragRevision = 0

    /// The ways the hiker picked or drew, by their two ends. Kept for ends no
    /// longer in the line, so a stop dragged away and back brings its choice
    /// back.
    @ObservationIgnored private var choices: [TrailLegEnds: TrailLegChoice] = [:]

    /// The ways chosen for the legs this line has, in drawing order.
    var chosenLegs: [TrailLegChoice] {
        legs.compactMap { choices[$0.ends] }
    }

    /// The lines drawn with a finger whose paths are not found yet, oldest
    /// first. Only `TrailDraft+Tracing.swift` writes this.
    @ObservationIgnored var heldLines: [TrailHeldLine] = []

    /// From the array the rows read, so the header and the last row cannot
    /// disagree.
    var distanceMeters: Double { distancesAlongLine.last ?? 0 }

    /// Read off ``slots``, not the points, so the screens that ask are not
    /// woken when a stop is named or moved.
    var canBeSaved: Bool { !slots.contains { $0.waypointIndex == nil } }

    /// Whether there is neither a line nor a place: places found before
    /// anything is drawn are work too.
    var isEmpty: Bool { waypoints.isEmpty && places.isEmpty }

    /// The route list's rows.
    ///
    /// **Stored, and written only when a row comes or goes.** The maker's
    /// screen builds its list from this, so a name, a drag or a height must not
    /// change it, or each would rebuild the screen.
    private(set) var slots = TrailStopSlot.rows(for: [], startIsOpen: false)

    /// The whole line's time at this mode's pace, or Apple Maps' where it said.
    var travelTime: TimeInterval {
        legs.reduce(0) { $0 + travelTime(of: $1.path) }
    }

    /// The whole line's time with its climb counted, by DIN 33466
    /// (``WalkingTimeEstimate``). Only for hiking, and only once
    /// ``TrailDraftElevation`` has the heights; ``travelTime`` otherwise.
    func travelTime(climb: RouteElevationSummary?) -> TimeInterval {
        travelTime * climbFactor(climb)
    }

    /// How much longer than ``travelTime`` the climb makes the line: 1 outside
    /// hiking, or without heights. A factor, so the alternatives on the map can
    /// be scaled by it too: they have no heights of their own, and are taken to
    /// climb like the route they would join.
    func climbFactor(_ climb: RouteElevationSummary?) -> Double {
        guard travelMode == .hiking,
              let gain = climb?.gainMeters,
              let loss = climb?.lossMeters else { return 1 }
        let flat = travelTime
        guard flat > 0 else { return 1 }
        let climbed = WalkingTimeEstimate.seconds(
            distanceMeters: distanceMeters,
            ascentMeters: gain,
            descentMeters: loss
        )
        return max(1, climbed / flat)
    }

    var coordinates: [CLLocationCoordinate2D] {
        waypoints.map(\.clCoordinate)
    }

    /// The whole line, in the shape a ``Hike`` is written in. The point where
    /// two legs meet is in both, and is kept once.
    var routeCoordinates: [RouteCoordinate] {
        guard !legs.isEmpty else { return waypoints.map(\.routeCoordinate) }
        return TrailLeg.flattened(legs)
    }

    var isRouting: Bool {
        legs.contains(where: \.snap.isRouting)
    }

    /// A refusal before a gap, because *Retry* can fix it, and a gap before
    /// routing in progress.
    var notice: TrailLegNotice? {
        if let refused = legs.first(where: \.snap.isRetryable) {
            return refused.snap.notice
        }
        if let gap = legs.first(where: \.snap.isDegraded) {
            return gap.snap.notice
        }
        return legs.first(where: \.snap.isRouting)?.snap.notice
    }

    var hasRetryableLegs: Bool {
        legs.contains(where: \.snap.isRetryable)
    }

    func append(_ coordinate: CLLocationCoordinate2D, named name: String = "") {
        waypoints.append(TrailWaypoint(coordinate: coordinate, name: name))
        startIsOpen = false
        rebuildLegs()
    }

    /// The resolved shapes are not stored, because the router answers them
    /// again from its own cache. The chosen ways are (``TrailLegChoice``).
    func replace(with stored: StoredTrailDraft) {
        cancelDrag()
        waypoints = stored.waypoints
        places = stored.places
        travelMode = stored.travelMode
        startIsOpen = stored.waypoints.count == 1 && stored.startIsOpen
        returnsToStart = stored.returnsToStart
        choices = Dictionary(stored.chosenLegs.map { ($0.ends, $0) }) { _, latest in latest }
        heldLines = []
        legs = []
        setSnapsToPaths(stored.snapsToPaths)
        rebuildLegs()
    }

    /// *Follow Paths* is a setting, not part of the drawing, and stays.
    func clear() {
        cancelDrag()
        choices = [:]
        heldLines = []
        guard !isEmpty else { return }
        waypoints = []
        places = []
        startIsOpen = false
        rebuildLegs()
    }

    /// The leg back to the start, which ``TrailReturnRow`` speaks for.
    var returnLeg: TrailLeg? { returnsToStart ? legs.last : nil }

    /// Straightens the line at once when the setting is turned off, so that it
    /// never claims to follow paths it no longer does.
    func setSnapsToPaths(_ snapping: Bool) {
        guard snapsToPaths != snapping else { return }
        snapsToPaths = snapping
        if !snapping { straightenLegs() }
    }

    /// Forgets every shape and choice made for the old mode: a road picked for
    /// driving is no choice about a footpath.
    func setTravelMode(_ mode: TrailTravelMode) {
        guard travelMode != mode else { return }
        cancelDrag()
        travelMode = mode
        choices = [:]
        straightenLegs()
    }

    /// Answers rather than traps for an index that is gone: rows are rebuilt
    /// while the list changes under them.
    func distanceAlongLine(toWaypointAt index: Int) -> Double {
        guard distancesAlongLine.indices.contains(index) else { return 0 }
        return distancesAlongLine[index]
    }

    /// Safe for an index that is gone, as ``distanceAlongLine(toWaypointAt:)``
    /// is.
    func role(ofWaypointAt index: Int) -> TrailStopRole {
        if waypoints.count == 1, startIsOpen { return .end }
        return TrailStopRole.of(waypointAt: index, in: waypoints.count, returnsToStart: returnsToStart)
    }

    func travelTime(of path: TrailLegPath) -> TimeInterval {
        path.travelTime ?? path.distanceMeters / travelMode.paceMetersPerSecond
    }

    func name(ofWaypointAt index: Int) -> String {
        guard waypoints.indices.contains(index) else { return "" }
        return waypoints[index].name
    }

    func leg(arrivingAtWaypointAt index: Int) -> TrailLeg? {
        guard index > 0, legs.indices.contains(index - 1) else { return nil }
        return legs[index - 1]
    }

    // MARK: - Routing, driven from the controller

    /// The legs that want an answer and do not have one, in drawing order.
    ///
    /// - Parameter retryingRefusals: true only for *Retry*, for the reason in
    ///   the header of `TrailDraftController.swift`.
    func legsAwaitingRoutes(retryingRefusals: Bool) -> [TrailLegEnds] {
        guard snapsToPaths else { return [] }
        return legs.compactMap { leg in
            switch leg.snap {
            case .freehand: leg.ends
            case .refused, .directionsUnavailable: retryingRefusals ? leg.ends : nil
            case .routing, .snapped, .unmapped: nil
            }
        }
    }

    /// The legs the trail graph joins no path for, which a download can change.
    /// Not those too far apart, whose ground is never looked up.
    var legsWithNoPath: [TrailLegEnds] {
        legs.filter { $0.snap == .unmapped(.noPathBetween) }.map(\.ends)
    }

    /// Puts those of `outdated` that still have no path back to be asked about,
    /// each drawn as it was: one along a way the hiker chose stays on it.
    func reopen(_ outdated: [TrailLegEnds]) {
        mutateLegs { leg in
            guard leg.snap == .unmapped(.noPathBetween), outdated.contains(leg.ends) else { return }
            leg.route.snap = .freehand
        }
    }

    /// Marks these legs as waiting in the turn of the edit, so that none is on
    /// screen as settled before its answer has come.
    func beginRouting(_ pending: [TrailLegEnds]) {
        let wanted = Set(pending)
        mutateLegs { leg in
            guard wanted.contains(leg.ends) else { return }
            leg.route.snap = .routing
        }
    }

    /// Takes an answer, if the leg it is about is still asking. Matched by ends
    /// rather than by index, because the list can change while a leg is routing.
    ///
    /// A way the hiker chose is drawn over the router's own, which is then
    /// offered in its place. Where the router found no way, the leg says so but
    /// is **still drawn along the way chosen**: Save keeps the line on screen,
    /// and a drawing reopened with no signal must not come back as straight
    /// lines. An end of that way whose access is unchecked is said instead of
    /// the missing path.
    func apply(_ route: TrailLegRoute, to ends: TrailLegEnds) {
        guard isAwaitingRoute(ends) else { return }
        let chosen = choices[ends]
        let offersWays = Self.offersWays(route.snap)
        mutateLegs { leg in
            guard leg.ends == ends, leg.snap.isRouting else { return }
            leg.route = route
            guard let chosen else { return }
            if offersWays {
                leg = leg.taking(chosen)
                choices[ends] = TrailLegChoice(leg)
            } else {
                leg.route.path = chosen.way
                if chosen.hasUncheckedAccess, !route.snap.isRetryable { leg.route.snap = chosen.snap }
            }
        }
    }

    /// Back to freehand, because cancelling is no failure to draw.
    func abandonRouting(of ends: TrailLegEnds) {
        guard isAwaitingRoute(ends) else { return }
        mutateLegs { leg in
            guard leg.ends == ends, leg.snap.isRouting else { return }
            leg.route.snap = .freehand
        }
    }

    /// Gives up on every leg still waiting, so that a draft resumed later does
    /// not come back dashed forever.
    func stopRouting() {
        releaseHeldLegs()
        mutateLegs { leg in
            guard leg.snap.isRouting else { return }
            leg.route.snap = .freehand
        }
    }

    // MARK: - Private

    /// One leg per adjacent pair, and for a loop one from the last point back
    /// to the first. That one carries the first point's id, which no other leg
    /// does.
    ///
    /// What is already known is kept by ``TrailLegEnds``, so adding a point
    /// costs one question. It is looked for in this order: a finger's line, the
    /// legs drawn now, then the way chosen, **only while the toggle is on**,
    /// because it puts a path on the line. Any other leg is asked about, one
    /// that was in the line before included: the router knows whether its
    /// answer still stands.
    ///
    /// A leg begun along its chosen way is still asked about: the router's
    /// answer brings the other ways to offer beside it.
    ///
    /// - Parameter drawn: the legs of a finger's line.
    /// - Parameter replaced: legs not to be kept as drawn now, though their
    ///   ends stay: the way back that a drawn one gives back.
    private func rebuildLegs(along drawn: [TrailLeg] = [], replacing replaced: [TrailLegEnds] = []) {
        if waypoints.count < Self.fewestPointsInALoop { returnsToStart = false }
        let resolved = legs.filter { !replaced.contains($0.ends) }.keyed(by: \.ends)
        let traced = drawn.keyed(by: \.ends)
        var rebuilt: [TrailLeg] = []
        rebuilt.reserveCapacity(waypoints.count)
        var pairs = Array(waypoints.adjacentPairs())
        if returnsToStart, let last = waypoints.last, let first = waypoints.first { pairs.append((last, first)) }
        for (previous, next) in pairs {
            let ends = TrailLegEnds(from: previous, to: next)
            var leg = if let known = traced[ends] ?? resolved[ends] {
                known
            } else if snapsToPaths, let chosen = choices[ends] {
                TrailLeg(chosen, snap: .freehand)
            } else {
                TrailLeg.straight(arrivingAt: next.id, along: ends)
            }
            leg.id = next.id
            rebuilt.append(leg)
        }
        refreshSlots()
        publish(rebuilt)
    }

    /// Every edit that can change the rows ends in `rebuildLegs`, which calls
    /// this.
    private func refreshSlots() {
        slots = TrailStopSlot.rows(for: waypoints, startIsOpen: startIsOpen)
    }

    private func straightenLegs() {
        releaseHeldLegs()
        mutateLegs { leg in leg.route = .straight(along: leg.ends, .freehand) }
    }

    /// Publishes the result once, not once per leg: the map and the list both
    /// act on each write.
    private func mutateLegs(_ change: (inout TrailLeg) -> Void) {
        var changed = legs
        for index in changed.indices { change(&changed[index]) }
        publish(changed)
    }

    private func publish(_ rebuilt: [TrailLeg]) {
        legs = rebuilt
        remeasure()
    }

    private func remeasure() {
        distancesAlongLine = Self.distances(along: legs, pointCount: waypoints.count)
        rankPlaces()
    }

    /// Called from ``remeasure()``, because a leg that snaps moves every
    /// place's distance too.
    ///
    /// **Off the main actor**: forty places against a snapped trail of a few
    /// thousand points is over a hundred thousand projections, asked again for
    /// every leg that lands.
    ///
    /// **One at a time**: a cancelled ranking already under way runs to its
    /// end, so the next waits for it. Side by side, thirty legs answered in a
    /// row took up to nine times the processor time.
    private func rankPlaces() {
        let overtaken = ranking
        overtaken?.cancel()
        guard !places.isEmpty, !legs.isEmpty else {
            placeRows = places.map { TrailPlaceRow(place: $0, anchor: nil) }
            return
        }
        ranking = Task { [weak self, rank, places, legs] in
            await overtaken?.value
            guard !Task.isCancelled else { return }
            let rows = await rank(places, legs)
            guard !Task.isCancelled else { return }
            self?.placeRows = rows
        }
    }

    /// `0` for the first point, then the total after each leg.
    private static func distances(along legs: [TrailLeg], pointCount: Int) -> [Double] {
        guard pointCount > 0 else { return [] }
        return legs.map(\.distanceMeters).reductions(0, +)
    }
}

// MARK: - Editing

/// The edits to a line already drawn. In this file because each ends in
/// `rebuildLegs()`, which is `private`, and in an extension because of
/// `type_body_length`.
extension TrailDraft {
    /// **The name does not go with it.** A point dragged half a kilometre up
    /// the hill is not at the hut any more. For a move that knows what it is
    /// moving to, use ``place(waypointAt:at:named:)``.
    func move(waypointAt index: Int, to coordinate: CLLocationCoordinate2D) {
        place(waypointAt: index, at: coordinate, named: "")
    }

    func place(
        waypointAt index: Int,
        at coordinate: CLLocationCoordinate2D,
        named name: String
    ) {
        guard waypoints.indices.contains(index) else { return }
        let standing = waypoints[index]
        let hasMoved = standing.latitude != coordinate.latitude || standing.longitude != coordinate.longitude
        let moved = TrailWaypoint(
            coordinate: coordinate,
            id: standing.id,
            name: name,
            // A height is of a spot, so it goes with the name.
            heightMeters: hasMoved ? nil : standing.heightMeters
        )
        guard moved != standing else { return }
        waypoints[index] = moved
        rebuildLegs()
    }

    /// **Not a change to the line**, so no leg is asked about again. By
    /// identity, because the list can have changed since the question, and never
    /// over a name the point already has: the hiker may have picked a place
    /// while the answer was in flight.
    func describe(waypointWith id: UUID, as name: String) {
        guard !name.isEmpty,
              let index = waypoints.firstIndex(where: { $0.id == id }),
              waypoints[index].name.isEmpty else { return }
        waypoints[index].name = name
    }

    /// On the same terms as a looked-up name.
    func describe(waypointWith id: UUID, heightMeters: Double) {
        guard let index = waypoints.firstIndex(where: { $0.id == id }),
              waypoints[index].heightMeters != heightMeters else { return }
        waypoints[index].heightMeters = heightMeters
    }

    /// Refused for a route too short to be a loop.
    func setReturnsToStart(_ returns: Bool) {
        let wanted = returns && waypoints.count >= Self.fewestPointsInALoop
        guard returnsToStart != wanted else { return }
        returnsToStart = wanted
        rebuildLegs()
    }

    /// With two points, a way back would be the way out walked twice.
    nonisolated static let fewestPointsInALoop = 3

    /// Leg *n* runs from waypoint *n* to *n + 1*, so the new point takes index
    /// *n + 1*.
    func insert(
        _ coordinate: CLLocationCoordinate2D,
        intoLegAt index: Int,
        named name: String = ""
    ) {
        guard legs.indices.contains(index) else { return }
        waypoints.insert(
            TrailWaypoint(coordinate: coordinate, name: name),
            at: index + 1
        )
        rebuildLegs()
    }

    /// A route cut down to one point keeps it in the field it was in, as Apple
    /// Maps does: delete the start of two, and what is left is still the
    /// destination.
    func remove(atOffsets offsets: IndexSet) {
        let kept = waypoints.enumerated().filter { !offsets.contains($0.offset) }
        guard kept.count != waypoints.count else { return }
        let wasDestination = kept.count == 1 && role(ofWaypointAt: kept[0].offset) == .end
        waypoints = kept.map(\.element)
        startIsOpen = wasDestination
        rebuildLegs()
    }

    /// Does nothing when that field is not open.
    func fill(
        _ role: TrailStopRole,
        with coordinate: CLLocationCoordinate2D,
        named name: String = ""
    ) {
        guard slots.contains(.open(role)) else { return }
        let point = TrailWaypoint(coordinate: coordinate, name: name)
        if role == .start {
            waypoints.insert(point, at: 0)
        } else {
            waypoints.append(point)
        }
        startIsOpen = waypoints.count == 1 && role == .end
        rebuildLegs()
    }

    /// `order` is the list's rows by identifier, as they now stand. The open
    /// fields can be dragged too, and a field takes its role from where it
    /// lands, so a lone point dragged under its open field becomes the
    /// destination. A list that does not name every point changes nothing.
    func arrangeRows(_ order: [String]) {
        let byRow = waypoints.keyed(by: \.id.uuidString)
        // Unique first, so that naming as many points as there are means naming
        // each exactly once.
        let points = order.uniqued().compactMap { byRow[$0] }
        guard points.count == waypoints.count else { return }
        let loneIsDestination = points.count == 1 && order.first != points[0].id.uuidString
        guard points != waypoints || loneIsDestination != startIsOpen else { return }
        waypoints = points
        startIsOpen = loneIsDestination
        rebuildLegs()
    }

    // MARK: Places

    /// Leaves out what is within ``TrailPlace/alreadyMarkedMeters`` of a place
    /// already here.
    func addPlaces(_ found: [TrailPlace]) {
        let fresh = TrailPointRanking.excluding(places, from: found)
        guard !fresh.isEmpty else { return }
        places.append(contentsOf: fresh)
        rankPlaces()
    }

    func removePlace(id: UUID) {
        guard let index = places.firstIndex(where: { $0.id == id }) else { return }
        places.remove(at: index)
        rankPlaces()
    }

    /// Answers which went, so that the caller can close a sheet about one of
    /// them.
    @discardableResult func removePlaces(drawnAs symbol: TrailPlaceSymbol) -> Set<UUID> {
        let removed = Set(places.filter { $0.symbol == symbol }.map(\.id))
        guard !removed.isEmpty else { return [] }
        places.removeAll { removed.contains($0.id) }
        rankPlaces()
        return removed
    }

    func place(id: UUID) -> TrailPlace? {
        places.first { $0.id == id }
    }

    /// Offers the shape it replaces in the alternative's place. Answers whether
    /// the leg still had it, because the map is drawn a moment after the line
    /// changes.
    @discardableResult func chooseAlternative(_ index: Int, forLegAt legIndex: Int) -> Bool {
        guard legs.indices.contains(legIndex),
              let chosen = legs[legIndex].choosing(alternative: index) else { return false }
        choices[chosen.ends] = TrailLegChoice(chosen)
        var updated = legs
        updated[legIndex] = chosen
        publish(updated)
        return true
    }

    /// Puts a drawn line's points on the route (`TrailDraft+Tracing.swift`). The
    /// ways drawn between them are kept as *chosen*, so each is on the map at
    /// once with nothing asked.
    ///
    /// - Parameter atStart: whether the points go in front of the route's one
    ///   point rather than after its last.
    /// - Parameter waiting: whether the line's paths are still being found. Its
    ///   ways are then the finger's and not a path's, so they are not chosen,
    ///   and their legs wait.
    func addTraced(
        _ points: [TrailWaypoint],
        atStart: Bool,
        ways: [TrailLegChoice],
        returningToStart: Bool,
        waiting: Bool = false
    ) {
        if !waiting {
            for way in ways { choices[way.ends] = way }
        }
        waypoints.insert(contentsOf: points, at: atStart ? 0 : waypoints.count)
        if waypoints.count != 1 { startIsOpen = false }
        if returningToStart, waypoints.count >= Self.fewestPointsInALoop { returnsToStart = true }
        rebuildLegs(along: ways.map { TrailLeg($0, snap: waiting ? .routing : nil) })
    }

    /// Takes a held line's points off the route again, and opens the loop it
    /// closed or gives back the way home it stood over. Answers the line as it
    /// stands now, or `nil`, changing nothing, for one that ``standing(_:)``
    /// refuses.
    func removeTraced(_ line: TrailHeldLine) -> TrailHeldLine? {
        guard let stood = standing(line) else { return nil }
        waypoints.removeAll { point in stood.points.contains { $0.id == point.id } }
        if line.closedLoop { returnsToStart = false }
        if waypoints.count == 1 { startIsOpen = line.startWasOpen }
        rebuildLegs(replacing: line.ways)
        return stood
    }

    /// Whether an answer in `snap` drew a way that a chosen one can be laid
    /// over.
    private static func offersWays(_ snap: TrailLegSnap) -> Bool {
        switch snap {
        case .snapped, .unmapped(.endpointOffNetwork): true
        case .freehand, .routing, .refused, .directionsUnavailable, .unmapped: false
        }
    }

    // MARK: A point under a finger

    func beginDrag(ofWaypointAt index: Int) -> Bool {
        guard waypoints.indices.contains(index) else { return false }
        drag = TrailWaypointDrag(
            index: index,
            coordinate: waypoints[index].clCoordinate,
            // The start of a loop is also where its last leg arrives.
            returningLegIndex: index == 0 && returnsToStart ? legs.indices.last : nil
        )
        dragRevision &+= 1
        return true
    }

    /// Runs at display rate: see the file header.
    func moveDrag(to coordinate: CLLocationCoordinate2D) {
        guard var moving = drag else { return }
        guard moving.latitude != coordinate.latitude
            || moving.longitude != coordinate.longitude else { return }
        moving.latitude = coordinate.latitude
        moving.longitude = coordinate.longitude
        drag = moving
        dragRevision &+= 1
    }

    /// Answers whether the point moved, which is whether there is anything to
    /// write down or route. Asked of the coordinate, not of the whole point:
    /// ``move(waypointAt:to:)`` drops the name, so a thumb resting on a named
    /// point would count as an edit.
    ///
    /// The drag is dropped **before** the waypoint is written, so the map's one
    /// observation pass never sees a point both moved and still moving.
    @discardableResult func endDrag() -> Bool {
        guard let finished = drag else { return false }
        cancelDrag()
        guard waypoints.indices.contains(finished.index) else { return false }
        let before = waypoints[finished.index]
        guard before.latitude != finished.latitude
            || before.longitude != finished.longitude else { return false }
        move(waypointAt: finished.index, to: finished.clCoordinate)
        return true
    }

    /// Puts the point back: a call arriving mid-drag, or the maker closing
    /// under one.
    func cancelDrag() {
        guard drag != nil else { return }
        drag = nil
        dragRevision &+= 1
    }
}

nonisolated extension TrailPlaceOrder {
    /// ``ordered(_:along:)`` against the legs end to end, off the main actor.
    @concurrent
    static func rows(_ places: [TrailPlace], along legs: [TrailLeg]) async -> [TrailPlaceRow] {
        ordered(places, along: TrailLeg.flattened(legs))
    }
}
