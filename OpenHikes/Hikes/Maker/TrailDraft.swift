//
//  TrailDraft.swift
//  OpenHikes
//
//  The trail being drawn, until Save turns it into an ordinary ``Hike``
//  (``TrailDraftSave``).
//
//  ``waypoints`` is what the hiker put down and ``legs`` is what runs between
//  them. The line on the map, the length and the saved route are all read off
//  the legs.
//
//  **This type routes nothing.** ``TrailDraftController`` asks
//  ``TrailLegRouting`` for the shapes. A new leg is born straight and
//  freehand, and is marked ``TrailLegSnap/routing`` in the turn the
//  controller asks about it, so a draft with no router draws no dashed line.
//
//  **A pin being dragged is not published through ``waypoints``.** It moves
//  at display rate, and every reader of a published array would run a body
//  pass per frame. It goes on ``drag``, untracked, with ``dragRevision``
//  beside it: the map reads the pair, the sheet reads neither, and
//  ``waypoints`` changes once, when the finger lifts.
//
//  ``places`` is what is near the line, so a place has no number:
//  ``rankPlaces()`` works out where along the line each one is.
//

import Algorithms
import CoreLocation
import Foundation
import Observation
import OpenHikesData

@Observable
final class TrailDraft {
    /// Starts the one task that ranks the places. See ``rankPlaces()``.
    init() {
        let (requests, continuation) = AsyncStream.makeStream(
            of: PlaceRanking.self,
            // Only the newest matters: a leg that lands while a ranking runs
            // has put that ranking's line out of date.
            bufferingPolicy: .bufferingNewest(1)
        )
        rankings = continuation
        Task { [weak self] in
            for await request in requests {
                let rows = await TrailPlaceOrder.rows(request.places, along: request.legs)
                guard let self else { return }
                // A ranking asked for since, or a draft with nothing left to
                // rank, has the last word.
                guard request.revision == rankRevision else { continue }
                if placeRows != rows { placeRows = rows }
            }
        }
    }

    /// Non-isolated, so that releasing the last reference never requires the
    /// main actor. Finishing the rankings ends the task that reads them.
    nonisolated deinit { rankings.finish() }

    /// The points, in route order.
    private(set) var waypoints: [TrailWaypoint] = []

    /// One leg per point after the first, in the same order, and for a loop one
    /// more, from the last point back to the first.
    private(set) var legs: [TrailLeg] = []

    /// Whether legs follow mapped paths. Written down with the points, so a
    /// draft resumed tomorrow goes on as it was being drawn.
    private(set) var snapsToPaths = true
    private(set) var travelMode: TrailTravelMode = .hiking

    /// Whether the one point in a one-point draft is the **destination**, with
    /// the start still open. False at any other count, where a row's place in
    /// the list says its role.
    private(set) var startIsOpen = false

    /// Whether a last leg goes from the last point back to the first.
    ///
    /// A fact about the route, never a second point on top of the first, so a
    /// loop stays closed while points are added before the way back.
    private(set) var returnsToStart = false

    /// How far along the line each waypoint is, and last, for a loop, the
    /// length of the whole. Empty for an empty draft.
    ///
    /// Stored, because rows that each measured from the start would cost the
    /// square of the number of points. Measured along the **legs**, so it is
    /// the path's length, the one the saved hike has.
    private(set) var distancesAlongLine: [Double] = []

    /// The places marked along this trail, in the order they were marked. A
    /// screen draws ``placeRows``.
    private(set) var places: [TrailPlace] = []

    /// The same places in the order they are met walking the line. Worked out
    /// off the main actor by ``rankPlaces()``, so it lands a moment after the
    /// edit.
    private(set) var placeRows: [TrailPlaceRow] = []

    /// Where rankings are asked for. See ``init()``.
    private let rankings: AsyncStream<PlaceRanking>.Continuation

    /// Which ranking was asked for last. An older one that finishes after it is
    /// not published.
    @ObservationIgnored private var rankRevision = 0

    /// The point under a finger. **Untracked, deliberately**: see the file
    /// header.
    @ObservationIgnored private(set) var drag: TrailWaypointDrag?

    /// Bumped whenever ``drag`` changes, for the map to observe. No SwiftUI
    /// body may read it.
    private(set) var dragRevision = 0

    /// The settled shapes this drawing has been given, by their two ends.
    /// Untracked: it is never drawn, and a cache write must not cost a body
    /// pass.
    @ObservationIgnored private var memo = TrailLegMemo()

    /// The ways the hiker picked over the router's own, by their two ends. Kept
    /// for ends no longer in the line, so a stop dragged away and back brings
    /// its choice back.
    @ObservationIgnored private var choices: [TrailLegEnds: TrailLegChoice] = [:]

    /// The ways chosen for the legs this line has, in drawing order: what is
    /// written down with the stops.
    var chosenLegs: [TrailLegChoice] {
        legs.compactMap { choices[$0.ends] }
    }

    /// The lines drawn with a finger that stand on the route as drawn until
    /// their paths are found, oldest first. Only `TrailDraft+Tracing.swift`
    /// writes this.
    @ObservationIgnored var heldLines: [TrailHeldLine] = []

    /// The line's length, from the array the rows read, so the header and the
    /// last row cannot disagree.
    var distanceMeters: Double { distancesAlongLine.last ?? 0 }

    /// Whether there is a line here at all. Read off ``slots``, not the points,
    /// so the screens that ask are not woken when a stop is named or moved.
    var canBeSaved: Bool { !slots.contains { $0.waypointIndex == nil } }

    /// Whether there is neither a line nor a place. It decides whether the
    /// stored draft is kept and whether Cancel asks, and places found before
    /// anything is drawn are work too.
    var isEmpty: Bool { waypoints.isEmpty && places.isEmpty }

    /// The route list's rows: two open fields over an empty draft, one beside a
    /// lone point, and the points themselves from two on.
    ///
    /// **Stored, and written only when a row comes or goes.** The maker's
    /// screen builds its list from this, so a name, a drag or a height must not
    /// change it, or each would rebuild the screen. The rows read those
    /// themselves (``TrailStopRowView``).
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
    /// hiking, or without heights.
    ///
    /// A factor, so the alternatives on the map can be scaled by it too. They
    /// have no heights of their own, and are taken to climb like the route they
    /// would join.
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

    /// Where the pins go.
    var coordinates: [CLLocationCoordinate2D] {
        waypoints.map(\.clCoordinate)
    }

    /// The whole line, flattened, in the shape a ``Hike`` is written in. The
    /// point where two legs meet is in both, and is kept once.
    var routeCoordinates: [RouteCoordinate] {
        guard !legs.isEmpty else { return waypoints.map(\.routeCoordinate) }
        return TrailLeg.flattened(legs)
    }

    /// Whether any leg is waiting for an answer.
    var isRouting: Bool {
        legs.contains(where: \.snap.isRouting)
    }

    /// What to say about the line as a whole: a refusal before a gap, because
    /// *Retry* can fix it, and a gap before routing in progress.
    var notice: TrailLegNotice? {
        if let refused = legs.first(where: \.snap.isRetryable) {
            return refused.snap.notice
        }
        if let gap = legs.first(where: \.snap.isDegraded) {
            return gap.snap.notice
        }
        return legs.first(where: \.snap.isRouting)?.snap.notice
    }

    /// Whether *Retry* has anything to do.
    var hasRetryableLegs: Bool {
        legs.contains(where: \.snap.isRetryable)
    }

    /// Appends a point at the end of the line.
    ///
    /// - Parameter name: empty for a point that is named afterwards or not at
    ///   all.
    func append(_ coordinate: CLLocationCoordinate2D, named name: String = "") {
        waypoints.append(TrailWaypoint(coordinate: coordinate, name: name))
        startIsOpen = false
        rebuildLegs()
    }

    /// Replaces the whole draft: a restore from disk. The resolved shapes are
    /// not stored, because the router answers them again from its own cache.
    /// The chosen ways are, because it cannot (`TrailLegChoice.swift`).
    func replace(
        with waypoints: [TrailWaypoint],
        places: [TrailPlace],
        snapsToPaths: Bool,
        travelMode: TrailTravelMode = .hiking,
        startIsOpen: Bool = false,
        chosenLegs: [TrailLegChoice] = [],
        returnsToStart: Bool = false
    ) {
        cancelDrag()
        self.waypoints = waypoints
        self.places = places
        self.travelMode = travelMode
        self.startIsOpen = waypoints.count == 1 && startIsOpen
        self.returnsToStart = returnsToStart
        memo = TrailLegMemo()
        choices = Dictionary(chosenLegs.map { ($0.ends, $0) }) { _, latest in latest }
        heldLines = []
        legs = []
        setSnapsToPaths(snapsToPaths)
        rebuildLegs()
    }

    /// Empties the draft, after a discard or a Save. *Follow Paths* is a
    /// setting, not part of the drawing, and stays.
    func clear() {
        cancelDrag()
        memo = TrailLegMemo()
        choices = [:]
        heldLines = []
        guard !isEmpty else { return }
        waypoints = []
        places = []
        startIsOpen = false
        rebuildLegs()
    }

    /// The leg back to the start. No point's row speaks for it:
    /// ``TrailReturnRow`` does.
    var returnLeg: TrailLeg? { returnsToStart ? legs.last : nil }

    /// Records the setting, and straightens the line at once when it is turned
    /// off, so that it never claims to follow paths it no longer does.
    /// ``TrailDraftController`` asks for the shapes again when it is turned on.
    func setSnapsToPaths(_ snapping: Bool) {
        guard snapsToPaths != snapping else { return }
        snapsToPaths = snapping
        if !snapping { straightenLegs() }
    }

    /// Changes the mode, and forgets every shape and choice made for the old
    /// one: a road picked for driving is no choice about a footpath.
    func setTravelMode(_ mode: TrailTravelMode) {
        guard travelMode != mode else { return }
        cancelDrag()
        travelMode = mode
        memo = TrailLegMemo()
        choices = [:]
        straightenLegs()
    }

    /// How far along the line a waypoint is. Answers rather than traps for an
    /// index that is gone: rows are rebuilt while the list changes under them.
    func distanceAlongLine(toWaypointAt index: Int) -> Double {
        guard distancesAlongLine.indices.contains(index) else { return 0 }
        return distancesAlongLine[index]
    }

    /// What the point at `index` is to this route. Safe for an index that is
    /// gone, as ``distanceAlongLine(toWaypointAt:)`` is.
    func role(ofWaypointAt index: Int) -> TrailStopRole {
        if waypoints.count == 1, startIsOpen { return .end }
        return TrailStopRole.of(waypointAt: index, in: waypoints.count, returnsToStart: returnsToStart)
    }

    /// How long a path takes: Apple Maps' estimate, or this mode's pace over
    /// the distance.
    func travelTime(of path: TrailLegPath) -> TimeInterval {
        path.travelTime ?? path.distanceMeters / travelMode.paceMetersPerSecond
    }

    /// What the point at `index` is called, or empty.
    func name(ofWaypointAt index: Int) -> String {
        guard waypoints.indices.contains(index) else { return "" }
        return waypoints[index].name
    }

    /// The leg arriving at a waypoint, or `nil` for the first point.
    func leg(arrivingAtWaypointAt index: Int) -> TrailLeg? {
        guard index > 0, legs.indices.contains(index - 1) else { return nil }
        return legs[index - 1]
    }

    // MARK: - Routing, driven from the controller

    /// The legs that want an answer and do not have one, in drawing order.
    ///
    /// - Parameter retryingRefusals: true only for *Retry*. Asking about a
    ///   refusal on every later edit would be one more request per point
    ///   against a server that has just said it is busy.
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

    /// Marks these legs as waiting, in the same turn the question is asked, so
    /// none is on screen as settled while its answer is in flight.
    func beginRouting(_ pending: [TrailLegEnds]) {
        let wanted = Set(pending)
        mutateLegs { leg in
            guard wanted.contains(leg.ends) else { return }
            leg.snap = .routing
        }
    }

    /// Takes an answer, if the leg it is about is still asking.
    ///
    /// Matched by ends rather than by index, because the list can change while
    /// a leg is routing. A leg straightened in the meantime is no longer
    /// ``TrailLegSnap/routing`` and takes nothing.
    ///
    /// A way the hiker chose is drawn over the router's own, which is then
    /// offered in its place. Where the router found no way, the leg says so but
    /// is **still drawn along the way chosen**: Save keeps the line on screen,
    /// and a drawing reopened with no signal must not come back as straight
    /// lines.
    func apply(_ route: TrailLegRoute, to ends: TrailLegEnds) {
        guard isAwaitingRoute(ends) else { return }
        let chosen = choices[ends]
        let offersWays = Self.offersWays(route.snap)
        mutateLegs { leg in
            guard leg.ends == ends, leg.snap.isRouting else { return }
            leg.coordinates = route.coordinates
            leg.distanceMeters = route.distanceMeters
            leg.snap = route.snap
            leg.travelTime = route.travelTime
            leg.alternatives = route.alternatives
            guard let chosen else { return }
            if offersWays {
                leg = leg.taking(chosen)
                choices[ends] = TrailLegChoice(leg)
            } else {
                leg.coordinates = chosen.coordinates
                leg.distanceMeters = chosen.distanceMeters
                leg.travelTime = chosen.travelTime
            }
        }
    }

    /// Gives up on one leg being asked about. Back to freehand, because
    /// cancelling is no failure to draw, and a leg left waiting is never asked
    /// about again.
    func abandonRouting(of ends: TrailLegEnds) {
        guard isAwaitingRoute(ends) else { return }
        mutateLegs { leg in
            guard leg.ends == ends, leg.snap.isRouting else { return }
            leg.snap = .freehand
        }
    }

    /// Gives up on every leg still waiting, when the maker closes, so that a
    /// draft resumed later does not come back dashed forever.
    func stopRouting() {
        releaseHeldLegs()
        mutateLegs { leg in
            guard leg.snap.isRouting else { return }
            leg.snap = .freehand
        }
    }

    // MARK: - Private

    /// One leg per adjacent pair, and for a loop one from the last point back
    /// to the first. That one arrives at the first point and carries its id,
    /// which no other leg does.
    ///
    /// What is already known is kept by ``TrailLegEnds``, the two places and
    /// not the two waypoints, so adding a point costs one question. It is
    /// looked for in this order: a drawn line still waiting, the legs drawn
    /// now, ``memo``, then the way chosen. The last two **only while the toggle
    /// is on**, because both put a path on the line.
    ///
    /// A leg begun along its chosen way is still asked about: the router's
    /// answer brings the other ways to offer beside it.
    ///
    /// - Parameter drawn: the ways of a finger's line whose paths are still
    ///   being found (``TrailHeldLine``).
    /// - Parameter replaced: legs not to be kept as drawn now, though their
    ///   ends stay: the way back that a drawn one takes the place of, or gives
    ///   back.
    private func rebuildLegs(waitingOn drawn: [TrailLegChoice] = [], replacing replaced: [TrailLegEnds] = []) {
        // Too few points to return.
        if returnsToStart, waypoints.count < Self.fewestPointsInALoop { returnsToStart = false }
        let resolved = legs.filter { !replaced.contains($0.ends) }.keyed(by: \.ends)
        let waiting = drawn.keyed(by: \.ends)
        var rebuilt: [TrailLeg] = []
        rebuilt.reserveCapacity(waypoints.count)
        var pairs = Array(waypoints.adjacentPairs())
        if returnsToStart, let last = waypoints.last, let first = waypoints.first { pairs.append((last, first)) }
        for (previous, next) in pairs {
            let ends = TrailLegEnds(from: previous, to: next)
            var leg = if let way = waiting[ends] {
                TrailLeg(way, snap: .routing)
            } else if let existing = resolved[ends] {
                existing
            } else if snapsToPaths, let remembered = memo.leg(ends, arrivingAt: next.id) {
                remembered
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

    /// Brings ``slots`` up to the points and the open field. Every edit that
    /// can change them ends in `rebuildLegs`, which calls this.
    private func refreshSlots() {
        let rows = TrailStopSlot.rows(for: waypoints, startIsOpen: startIsOpen)
        if slots != rows { slots = rows }
    }

    /// Drops every leg back to the straight line between its ends.
    private func straightenLegs() {
        releaseHeldLegs()
        mutateLegs { leg in
            leg.coordinates = leg.ends.straightCoordinates
            leg.distanceMeters = leg.ends.straightDistanceMeters
            leg.snap = .freehand
            leg.travelTime = nil
            leg.alternatives = []
        }
    }

    /// Runs `change` over every leg and publishes the result once, not once per
    /// leg: the map and the list both act on each write.
    private func mutateLegs(_ change: (inout TrailLeg) -> Void) {
        var changed = legs
        for index in changed.indices { change(&changed[index]) }
        publish(changed)
    }

    private func publish(_ rebuilt: [TrailLeg]) {
        // Before the comparison, not after it: the memo has to see every
        // settled shape, whether or not the array changed.
        memo.remember(rebuilt)
        if legs != rebuilt { legs = rebuilt }
        remeasure()
    }

    private func remeasure() {
        let measured = Self.distances(along: legs, pointCount: waypoints.count)
        if distancesAlongLine != measured { distancesAlongLine = measured }
        rankPlaces()
    }

    /// Puts the places back in the order the line meets them. Called from
    /// ``remeasure()``, because a leg that snaps moves every place's distance
    /// too.
    ///
    /// **Off the main actor**: forty places against a snapped trail of a few
    /// thousand points is over a hundred thousand projections, asked again for
    /// every leg that lands. With no places or no line there is nothing to
    /// project, and it is settled here.
    private func rankPlaces() {
        rankRevision &+= 1
        guard !places.isEmpty, !legs.isEmpty else {
            let rows = places.map { TrailPlaceRow(place: $0, anchor: nil) }
            if placeRows != rows { placeRows = rows }
            return
        }
        rankings.yield(PlaceRanking(places: places, legs: legs, revision: rankRevision))
    }

    /// One running total per waypoint: `0` for the first point, then the total
    /// after each leg.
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
    /// Moves one point to a new place: what a drag commits.
    ///
    /// **The name does not go with it.** A point dragged half a kilometre up
    /// the hill is not at the hut any more. ``TrailStopNaming`` looks up the
    /// new spot. For a move that knows what it is moving to, use
    /// ``place(waypointAt:at:named:)``.
    func move(waypointAt index: Int, to coordinate: CLLocationCoordinate2D) {
        place(waypointAt: index, at: coordinate, named: "")
    }

    /// Moves one point to a named place: what picking a search result commits.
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

    /// Writes the name ``TrailStopNaming`` looked up. **Not a change to the
    /// line**, so no leg is asked about again.
    ///
    /// By identity, because the list can have changed since the question, and
    /// never over a name the point already has: the hiker may have picked a
    /// place while the answer was in flight.
    func describe(waypointWith id: UUID, as name: String) {
        guard !name.isEmpty,
              let index = waypoints.firstIndex(where: { $0.id == id }),
              waypoints[index].name.isEmpty else { return }
        waypoints[index].name = name
    }

    /// Writes how high a point stands, on the same terms as a looked-up name:
    /// by identity, and not a change to the line.
    func describe(waypointWith id: UUID, heightMeters: Double) {
        guard let index = waypoints.firstIndex(where: { $0.id == id }),
              waypoints[index].heightMeters != heightMeters else { return }
        waypoints[index].heightMeters = heightMeters
    }

    /// Closes the route into a loop, or opens it again. Refused for a route too
    /// short to be one.
    func setReturnsToStart(_ returns: Bool) {
        let wanted = returns && waypoints.count >= Self.fewestPointsInALoop
        guard returnsToStart != wanted else { return }
        returnsToStart = wanted
        rebuildLegs()
    }

    /// With two points, a way back would be the way out walked twice.
    nonisolated static let fewestPointsInALoop = 3

    /// Puts a point into the middle of a leg. Leg *n* runs from waypoint *n* to
    /// *n + 1*, so the new point takes index *n + 1*.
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

    /// Takes points out of the line. A route cut down to one point keeps it in
    /// the field it was in, as Apple Maps does: delete the start of two, and
    /// what is left is still the destination.
    func remove(atOffsets offsets: IndexSet) {
        let kept = waypoints.enumerated().filter { !offsets.contains($0.offset) }
        guard kept.count != waypoints.count else { return }
        let wasDestination = kept.count == 1 && role(ofWaypointAt: kept[0].offset) == .end
        waypoints = kept.map(\.element)
        startIsOpen = wasDestination
        rebuildLegs()
    }

    /// Fills the first open field, the start before the destination, and
    /// answers whether there was one.
    @discardableResult func fillOpenField(
        with coordinate: CLLocationCoordinate2D,
        named name: String = ""
    ) -> Bool {
        guard case .open(let role) = slots.first(where: { $0.waypointIndex == nil }) else { return false }
        fill(role, with: coordinate, named: name)
        return true
    }

    /// Fills the open start or destination. Does nothing when that field is not
    /// open.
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

    /// Puts the points in the order the list's rows now stand in, by row
    /// identifier: what a drag in the list commits.
    ///
    /// The open fields can be dragged too, and a field takes its role from
    /// where it lands, so a lone point dragged under its open field becomes the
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

    /// Reorders the line by offsets: VoiceOver's *Move Up* and *Move Down*.
    func moveWaypoints(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let reordered = Self.moving(waypoints, from: offsets, to: destination)
        guard reordered != waypoints else { return }
        waypoints = reordered
        rebuildLegs()
    }

    // MARK: Places

    /// Adds what a place search found, leaving out what is within
    /// ``TrailPointRanking/alreadyMarkedMeters`` of a place already here.
    func addPlaces(_ found: [TrailPlace]) {
        let fresh = TrailPointRanking.excluding(places, from: found)
        guard !fresh.isEmpty else { return }
        places.append(contentsOf: fresh)
        rankPlaces()
    }

    /// Takes one place off this trail.
    func removePlace(id: UUID) {
        guard let index = places.firstIndex(where: { $0.id == id }) else { return }
        places.remove(at: index)
        rankPlaces()
    }

    /// Takes every place drawn as `symbol` off this trail, and answers which
    /// went, so that the caller can close a sheet about one of them.
    @discardableResult func removePlaces(drawnAs symbol: TrailPlaceSymbol) -> Set<UUID> {
        let removed = Set(places.filter { $0.symbol == symbol }.map(\.id))
        guard !removed.isEmpty else { return [] }
        places.removeAll { removed.contains($0.id) }
        rankPlaces()
        return removed
    }

    /// The place with this identity, or `nil` for one that has gone.
    func place(id: UUID) -> TrailPlace? {
        places.first { $0.id == id }
    }

    /// Draws alternative `index` for the leg at `legIndex`, and offers the
    /// shape it replaces in its place: a tap on a grey route on the map.
    func chooseAlternative(_ index: Int, forLegAt legIndex: Int) {
        guard legs.indices.contains(legIndex),
              let chosen = legs[legIndex].choosing(alternative: index) else { return }
        choices[chosen.ends] = TrailLegChoice(chosen)
        var updated = legs
        updated[legIndex] = chosen
        publish(updated)
    }

    /// Puts a drawn line's points on the route, with the ways drawn between
    /// them (`TrailDraft+Tracing.swift`).
    ///
    /// Each way is kept as *chosen* and remembered as its leg's shape, so it is
    /// on the map at once with nothing asked, and is written down with the
    /// stops.
    ///
    /// - Parameter atStart: whether the points go in front of the route's one
    ///   point rather than after its last.
    /// - Parameter waiting: whether the line's paths are still being found. Its
    ///   ways are then legs that wait, and are neither chosen nor remembered:
    ///   they are the finger's, not a path's.
    func addTraced(
        _ points: [TrailWaypoint],
        atStart: Bool,
        ways: [TrailLegChoice],
        returningToStart: Bool,
        waiting: Bool = false
    ) {
        if !waiting {
            for way in ways {
                choices[way.ends] = way
                memo.remember(TrailLeg(way))
            }
        }
        waypoints.insert(contentsOf: points, at: atStart ? 0 : waypoints.count)
        if waypoints.count != 1 { startIsOpen = false }
        if returningToStart, waypoints.count >= Self.fewestPointsInALoop { returnsToStart = true }
        rebuildLegs(waitingOn: waiting ? ways : [], replacing: ways.map(\.ends))
    }

    /// Takes a held line's points off the route again, and opens the loop it
    /// closed or gives back the way home it stood over.
    ///
    /// Answers the line with its points as they stand now, with whatever has
    /// been looked up about each, or `nil`, changing nothing, if the route is
    /// no longer as the line left it (``standing(_:)``).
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

    /// Takes hold of a point. Answers whether there was one to take.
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

    /// Moves the held point. Runs at display rate: see the file header.
    func moveDrag(to coordinate: CLLocationCoordinate2D) {
        guard var moving = drag else { return }
        guard moving.latitude != coordinate.latitude
            || moving.longitude != coordinate.longitude else { return }
        moving.latitude = coordinate.latitude
        moving.longitude = coordinate.longitude
        drag = moving
        dragRevision &+= 1
    }

    /// Lets go, and writes where the point ended up. Returns whether it moved,
    /// which is whether there is anything to write down or route.
    ///
    /// The drag is dropped **before** the waypoint is written, so the map's one
    /// observation pass never sees a point both moved and still moving.
    /// **Whether it moved is asked of the coordinate**, not of the whole point:
    /// ``move(waypointAt:to:)`` drops the name, so a thumb resting on a named
    /// point would count as an edit.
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

    /// Lets go and puts the point back: a call arriving mid-drag, or the maker
    /// closing under one.
    func cancelDrag() {
        guard drag != nil else { return }
        drag = nil
        dragRevision &+= 1
    }

    // MARK: - Private

    /// `Array.move(fromOffsets:toOffset:)`, which SwiftUI declares and this
    /// type does not import.
    ///
    /// The destination is an offset **into the list as it stands**, so it
    /// shifts back by the rows lifted out from before it. Without that a row
    /// dragged down lands one place off.
    private static func moving(
        _ waypoints: [TrailWaypoint],
        from offsets: IndexSet,
        to destination: Int
    ) -> [TrailWaypoint] {
        let (kept, liftedOffsets) = waypoints.indices.partitioned(by: offsets.contains)
        let lifted = liftedOffsets.map { waypoints[$0] }
        guard !lifted.isEmpty else { return waypoints }
        var remaining = kept.map { waypoints[$0] }
        let landing = destination - offsets.count { $0 < destination }
        remaining.insert(contentsOf: lifted, at: min(max(landing, 0), remaining.count))
        return remaining
    }
}

/// One ranking asked of the task in ``TrailDraft/init()``.
nonisolated struct PlaceRanking: Sendable {
    let places: [TrailPlace]
    let legs: [TrailLeg]
    let revision: Int
}

nonisolated extension TrailPlaceOrder {
    /// ``ordered(_:along:)`` against the legs end to end, off the main actor.
    @concurrent
    static func rows(_ places: [TrailPlace], along legs: [TrailLeg]) async -> [TrailPlaceRow] {
        ordered(places, along: TrailLeg.flattened(legs))
    }
}
