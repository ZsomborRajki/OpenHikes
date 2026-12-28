//
//  MapCoordinatorTests+NearestLine.swift
//  OpenHikesTests
//
//  The one question every tap on a line asks,
//  ``MapView/Coordinator/nearestLine(to:among:in:)``: what it answers however
//  the camera is held, and what it does not project to answer it.
//

import CoreLocation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

// swiftlint:disable no_magic_numbers

/// A map that counts the points it is asked to project.
private final class ProjectionCountingMapView: MKMapView {
    private(set) var projections = 0

    override func convert(_ coordinate: CLLocationCoordinate2D, toPointTo view: UIView?) -> CGPoint {
        projections += 1
        return super.convert(coordinate, toPointTo: view)
    }
}

extension MapCoordinatorTests {
    nonisolated private enum Pass {
        static let latitude: Double = 47.63
        static let longitude: Double = 12.86
        static let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        static let span: Double = 0.05
        static let points = 41
        @MainActor static let tolerance = MapView.Coordinator.lineTapTolerancePoints
        static let size = CGSize(width: 390, height: 844)
        /// A walk of days, far longer than a map this close shows of it.
        static let longSpan: Double = 0.6
        static let longPoints = 4001
        static let cameraMeters: Double = 3000
    }

    /// A line due north through the middle of the pass, moved `east` degrees.
    private static func northward(east: Double = 0) -> [RouteCoordinate] {
        (0..<Pass.points).map { index in
            RouteCoordinate(
                latitude: Pass.latitude + (Double(index) / Double(Pass.points - 1) - 0.5) * Pass.span / 2,
                longitude: Pass.longitude + east
            )
        }
    }

    private static func polyline(_ route: [RouteCoordinate]) -> MKPolyline {
        let coordinates = route.map(\.clCoordinate)
        return MKPolyline(coordinates: coordinates, count: coordinates.count)
    }

    private func mapOverThePass<Map: MKMapView>(_ type: Map.Type) -> Map {
        let map = type.init(frame: CGRect(origin: .zero, size: Pass.size))
        map.setRegion(
            MKCoordinateRegion(
                center: Pass.center,
                span: MKCoordinateSpan(latitudeDelta: Pass.span, longitudeDelta: Pass.span)
            ),
            animated: false
        )
        return map
    }

    private func screenPoint(_ longitude: Double, in map: MKMapView) -> CGPoint {
        map.convert(CLLocationCoordinate2D(latitude: Pass.latitude, longitude: longitude), toPointTo: map)
    }

    // MARK: - What a miss costs

    /// An open preview's line is a whole recording, thousands of points, and
    /// most taps are nowhere near it.
    @Test("a tap far from an open shared hike's line opens nothing and projects none of it")
    func aMissProjectsNothing() {
        let coordinator = MapView.Coordinator()
        coordinator.communityRoutes = [
            CommunityRouteDrawing(line: CommunityRouteLine(
                listing: .stub(id: "previewed"),
                coordinates: Self.northward(),
                isPreviewed: true
            )),
        ]
        let map = mapOverThePass(ProjectionCountingMapView.self)
        let onTheLine = screenPoint(Pass.longitude, in: map)
        let wellAway = screenPoint(Pass.longitude + Pass.span / 4, in: map)
        let before = map.projections

        #expect(coordinator.communityListing(forTapAt: wellAway, in: map) == nil)
        #expect(map.projections == before)

        #expect(coordinator.communityListing(forTapAt: onTheLine, in: map)?.id == "previewed")
        #expect(map.projections == before + Pass.points, "a hit is what projects the line")
    }

    @Test("a hit on a long route projects only the part near the tap")
    func aHitProjectsTheNearbyStretch() {
        let map = mapOverThePass(ProjectionCountingMapView.self)
        let tap = screenPoint(Pass.longitude, in: map)
        let coordinates = (0..<Pass.longPoints).map { index in
            let along = (Double(index) / Double(Pass.longPoints - 1) - 0.5) * Pass.longSpan
            return CLLocationCoordinate2D(latitude: Pass.latitude + along, longitude: Pass.longitude)
        }
        let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
        let before = map.projections
        let hit = MapView.Coordinator().nearestLine(to: tap, among: [line], in: map)

        #expect(hit == 0)
        #expect(map.projections > before, "distance is still measured in screen points")
        #expect(map.projections - before < Pass.longPoints / 10)
    }

    @Test("when the whole hike fits under the tap each vertex is projected once")
    func aDistantHikeProjectsEachVertexOnce() {
        let map = mapOverThePass(ProjectionCountingMapView.self)
        let tap = screenPoint(Pass.longitude, in: map)
        let coordinates = (0..<Pass.longPoints).map { index in
            let along = CGFloat(index) / CGFloat(Pass.longPoints - 1) - 0.5
            let point = CGPoint(x: tap.x + Pass.tolerance * along, y: tap.y)
            return map.convert(point, toCoordinateFrom: map)
        }
        let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
        let before = map.projections
        let hit = MapView.Coordinator().nearestLine(to: tap, among: [line], in: map)

        #expect(hit == 0)
        #expect(map.projections - before == Pass.longPoints)
    }

    @Test("a long leg crossing the tap is kept, and a detour around it leaves no shortcut")
    func crossingAndDetour() {
        let map = mapOverThePass(MKMapView.self)
        let tap = screenPoint(Pass.longitude, in: map)
        let reach = 2 * Pass.tolerance
        func point(_ x: CGFloat, _ y: CGFloat) -> CLLocationCoordinate2D {
            map.convert(CGPoint(x: tap.x + x * reach, y: tap.y + y * reach), toCoordinateFrom: map)
        }
        // Two corners have bounds over the tap. The line between them runs
        // round the far side of the square.
        let corners = [point(-1, 0), point(0, -1), point(1, -1), point(1, 1), point(0, 1), point(-1, 0)]
        let around = corners.flatMap { Array(repeating: $0, count: 64) }
        let detour = MKPolyline(coordinates: around, count: around.count)
        let across = Array(repeating: point(-1, 0), count: 65) + [point(1, 0)]
        let crossing = MKPolyline(coordinates: across, count: across.count)
        let coordinator = MapView.Coordinator()
        #expect(coordinator.nearestLine(to: tap, among: [detour], in: map) == nil)
        #expect(coordinator.nearestLine(to: tap, among: [detour, crossing, crossing], in: map) == 1)
    }

    // MARK: - However the camera is held

    /// The step that spares a miss the projection must never cost a hit. A
    /// tilted map close to a long line has most of it behind the camera, and
    /// a line across the date line runs past the edge of the world.
    @Test(
        "a tap within a fingertip of a line finds it on a map turned and tilted",
        arguments: [Pass.longitude, 179.98], [0.0, 37, 200]
    )
    func aTurnedAndTiltedMapKeepsItsHits(longitude: Double, heading: Double) {
        let center = CLLocationCoordinate2D(latitude: Pass.latitude, longitude: longitude)
        let coordinates = (0..<Pass.longPoints).map { index in
            let along = (Double(index) / Double(Pass.longPoints - 1) - 0.5) * Pass.longSpan
            let east = longitude + along
            return CLLocationCoordinate2D(
                latitude: Pass.latitude + along / 2,
                longitude: east > 180 ? east - 360 : east
            )
        }
        let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
        let coordinator = MapView.Coordinator()
        let map = MKMapView(frame: CGRect(origin: .zero, size: Pass.size))
        for pitch in [0.0, 20, 35] {
            map.camera = MKMapCamera(
                lookingAtCenter: center,
                fromDistance: Pass.cameraMeters,
                pitch: pitch,
                heading: heading
            )
            #expect(map.camera.pitch.isApproximatelyEqual(to: pitch, absoluteTolerance: 0.1))
            let middle = map.convert(center, toPointTo: map)
            let reach = Pass.tolerance - 1
            for (dx, dy) in [(0, 0), (reach, 0), (-reach, 0), (0, reach), (0, -reach)] {
                let tap = CGPoint(x: middle.x + dx, y: middle.y + dy)
                #expect(coordinator.nearestLine(to: tap, among: [line], in: map) == 0, "pitch \(pitch), \(dx), \(dy)")
            }
        }
    }

    @Test("a line of no points is never under a tap, and one of a single point is where it is")
    func aLineOfNoLength() {
        let coordinator = MapView.Coordinator()
        let map = mapOverThePass(MKMapView.self)
        let tap = screenPoint(Pass.longitude, in: map)

        #expect(coordinator.nearestLine(to: tap, among: [Self.polyline([])], in: map) == nil)
        let single = [RouteCoordinate(latitude: Pass.latitude, longitude: Pass.longitude)]
        #expect(coordinator.nearestLine(to: tap, among: [Self.polyline([]), Self.polyline(single)], in: map) == 1)
    }

    // MARK: - The maker's legs and its alternatives

    /// A coordinator drawing one leg, and one grey alternative `east` of it.
    private func makerDrawing(alternativeEast east: Double) -> MapView.Coordinator {
        let coordinator = MapView.Coordinator()
        coordinator.trailDraftOverlays = [Self.polyline(Self.northward())]
        let alternative = Self.polyline(Self.northward(east: east))
        coordinator.trailDraftRouteChoices.lines = [alternative]
        coordinator.trailDraftRouteChoices.choices[ObjectIdentifier(alternative)] =
            TrailDraftRouteChoice(legIndex: 0, alternativeIndex: 0)
        return coordinator
    }

    /// The two share their ends, and often most of their way, where only the
    /// drawn one can be seen.
    @Test("a drawn leg as near as a grey alternative keeps the tap")
    func aLegAsNearAsAnAlternativeWins() {
        let coordinator = makerDrawing(alternativeEast: 0)
        let map = mapOverThePass(MKMapView.self)
        var beside = screenPoint(Pass.longitude, in: map)
        beside.x += Pass.tolerance / 2

        #expect(coordinator.trailDraftAlternative(at: beside, in: map) == nil)
        coordinator.trailDraftOverlays = []
        #expect(coordinator.trailDraftAlternative(at: beside, in: map) != nil, "the alternative was under the tap")
    }

    @Test("a grey alternative nearer than the drawn leg takes the tap")
    func aNearerAlternativeWins() {
        let map = mapOverThePass(MKMapView.self)
        // Both within a fingertip of the tap.
        let degreesPerPoint = map.region.span.longitudeDelta / map.bounds.width
        let apart = Pass.tolerance * 0.8
        let coordinator = makerDrawing(alternativeEast: degreesPerPoint * apart)
        var tap = screenPoint(Pass.longitude, in: map)
        #expect(coordinator.trailDraftAlternative(at: tap, in: map) == nil)

        tap.x += apart
        #expect(
            coordinator.trailDraftAlternative(at: tap, in: map)
                == TrailDraftRouteChoice(legIndex: 0, alternativeIndex: 0)
        )
    }

    // MARK: - A pause

    /// The selected hike's line is one overlay with its pauses left in it, and
    /// a library line is its walked runs: the dotted gap is the hike's own to
    /// tap only while it is selected.
    @Test("a tap in a pause's gap finds the selected hike's line and not a library hike's")
    func aTapInAPausesGap() {
        let whole = Self.northward()
        let south = Array(whole.prefix(Pass.points / 4))
        let north = Array(whole.suffix(Pass.points / 4))
        let coordinator = MapView.Coordinator()
        let map = mapOverThePass(MKMapView.self)
        let inTheGap = screenPoint(Pass.longitude, in: map)

        coordinator.routeOverlay = Self.polyline(south + north)
        #expect(coordinator.isTapOnDrawnRoute(at: inTheGap, in: map))

        let hikeID = UUID()
        let runs = [south, north].map { $0.map(\.clCoordinate) }
        let line = LibraryLine(hikeID: hikeID, tintHex: "#FF0000", runs: runs, revision: 1)
        coordinator.libraryMap.drawings = [LibraryLineDrawing(line: line)]
        #expect(coordinator.libraryHikeID(forTapAt: inTheGap, in: map) == nil)
        for run in [south, north] {
            let onTheRun = map.convert(run[run.count / 2].clCoordinate, toPointTo: map)
            #expect(coordinator.libraryHikeID(forTapAt: onTheRun, in: map) == hikeID)
        }
    }
}

// swiftlint:enable no_magic_numbers
