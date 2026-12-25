//
//  MapCoordinatorTests+RouteTrim.swift
//  OpenHikesTests
//
//  *Edit Route*'s half of the map: the two handles and the two covers appear
//  with a visit and go with it, follow the cuts, and a handle under a finger
//  slides along the line and takes the map's scrolling for as long as it is
//  held. See `MapRouteTrim.swift`.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

extension MapCoordinatorTests {
    /// A map with `route` drawn and on screen, and a visit to *Edit Route* on
    /// it.
    private func trimming(
        _ coordinator: MapView.Coordinator,
        route: [RouteCoordinate] = Fixture.ridgeRoute,
        sources: RouteEditSources? = nil
    ) async -> (map: MKMapView, session: RouteTrimSession) {
        let view = mapView(route: Self.route(coordinates: route))
        let map = makeMap(view, coordinator)
        view.update(map, coordinator)
        // A map under test is in no window, so nothing frames the line for it.
        var points = Fixture.coordinates(route)
        let bounds = MKPolyline(coordinates: &points, count: points.count).boundingMapRect
        var region = MKCoordinateRegion(bounds)
        region.span.latitudeDelta *= 2
        region.span.longitudeDelta = max(region.span.longitudeDelta * 2, region.span.latitudeDelta)
        map.setRegion(region, animated: false)
        let session = RouteTrimSession()
        await session.load(sources ?? RouteEditSources(current: route))
        session.show(on: routeTrim)
        await settle(until: "the trim's handles to be on the map") {
            coordinator.routeTrimMap.endHandle != nil
        }
        return (map, session)
    }

    @Test("a visit puts a handle on each end and a cover for each, and its end takes them off")
    func aTrimIsDrawnForItsVisit() async throws {
        let coordinator = MapView.Coordinator()
        let (map, session) = await trimming(coordinator)
        defer { detach(map) }

        let start = try #require(coordinator.routeTrimMap.startHandle)
        let end = try #require(coordinator.routeTrimMap.endHandle)
        let first = try #require(Fixture.ridgeRoute.first)
        let last = try #require(Fixture.ridgeRoute.last)
        #expect(start.coordinate.latitude == first.latitude)
        #expect(end.coordinate.latitude == last.latitude)
        #expect(map.annotations.contains { $0 === start })
        let leading = try #require(coordinator.routeTrimMap.leadingCover)
        let trailing = try #require(coordinator.routeTrimMap.trailingCover)
        #expect(map.overlays.contains { $0 === leading })
        #expect(map.overlays.contains { $0 === trailing })
        #expect(leading.pointCount == Fixture.ridgeRoute.count)

        session.end()
        await settle(until: "the trim to leave the map") { coordinator.routeTrimMap.endHandle == nil }

        #expect(!map.annotations.contains { $0 is RouteTrimHandleAnnotation })
        #expect(!map.overlays.contains { $0 === leading || $0 === trailing })
        #expect(coordinator.routeTrimMap.session == nil)
    }

    @Test("a cover is stroked from the line's end as far as its cut, and hidden until there is one")
    func theCoversFollowTheCuts() async throws {
        let coordinator = MapView.Coordinator()
        let (map, session) = await trimming(coordinator)
        defer { detach(map) }
        let leading = try #require(coordinator.routeTrimMap.leadingCover)
        let trailing = try #require(coordinator.routeTrimMap.trailingCover)
        let before = try #require(coordinator.mapView(map, rendererFor: leading) as? MKPolylineRenderer)
        let after = try #require(coordinator.mapView(map, rendererFor: trailing) as? MKPolylineRenderer)
        #expect(before.alpha == 0, "nothing is cut off the start")
        #expect(after.alpha == 0)

        session.move(.end, to: session.totalMeters * 0.6)
        await settle(until: "the trailing cover to follow its cut") {
            (coordinator.routeTrimMap.trailingRenderer?.strokeStart ?? 1) < 1
        }

        // Whichever renderer the map holds by now: MapKit may have asked for
        // its own since.
        let drawn = try #require(coordinator.routeTrimMap.trailingRenderer)
        #expect(drawn.strokeStart.isApproximatelyEqual(to: 0.6, absoluteTolerance: 0.01))
        #expect(drawn.strokeEnd == 1)
        #expect(drawn.alpha == 1)
        #expect(coordinator.routeTrimMap.leadingRenderer?.alpha == 0)
        let end = try #require(coordinator.routeTrimMap.endHandle)
        let cut = try #require(session.line).spot(of: .end, at: session.endMeters)
        #expect(end.coordinate.latitude == cut.coordinate.latitude)
    }

    @Test("a press on a handle takes hold of it, and a press elsewhere of nothing")
    func pressingAHandle() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let (map, _) = await trimming(coordinator)
        defer { detach(map) }
        let start = try #require(coordinator.routeTrimMap.startHandle)
        let end = try #require(coordinator.routeTrimMap.endHandle)

        let onTheStart = map.convert(start.coordinate, toPointTo: map)
        let onTheEnd = map.convert(end.coordinate, toPointTo: map)
        #expect(coordinator.routeTrimHandle(at: onTheStart, in: map) == .start)
        #expect(coordinator.routeTrimHandle(at: onTheEnd, in: map) == .end)
        let between = CGPoint(x: (onTheStart.x + onTheEnd.x) / 2, y: (onTheStart.y + onTheEnd.y) / 2)
        #expect(coordinator.routeTrimHandle(at: between, in: map) == nil)
        #expect(!coordinator.beginRouteTrimDrag(at: between, in: map))
        #expect(map.isScrollEnabled)
        #endif
    }

    @Test("dragging a handle slides its cut along the line and gives the map back after")
    func draggingAHandle() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let (map, session) = await trimming(coordinator)
        defer { detach(map) }
        let end = try #require(coordinator.routeTrimMap.endHandle)
        let total = session.totalMeters

        #expect(coordinator.beginRouteTrimDrag(at: map.convert(end.coordinate, toPointTo: map), in: map))
        #expect(!map.isScrollEnabled, "the map stops moving under a handle that is moving over it")

        // To the line's fourth point, which is three fifths of the way along.
        let target = Fixture.ridgeRoute[3].clCoordinate
        coordinator.moveRouteTrimDrag(to: map.convert(target, toPointTo: map), in: map)

        #expect(session.endMeters.isApproximatelyEqual(to: total * 0.6, absoluteTolerance: total * 0.02))
        #expect(session.startMeters == 0)
        #expect(end.coordinate.latitude.isApproximatelyEqual(to: target.latitude, absoluteTolerance: 0.0001))

        coordinator.releaseRouteTrimDrag(on: map)
        #expect(map.isScrollEnabled)
        #expect(coordinator.routeTrimMap.held == nil)
        #endif
    }

    @Test("a press the hiker did not end leaves its handle where it was dragged to")
    func aPressTakenAwayLeavesItsHandle() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let (map, session) = await trimming(coordinator)
        defer { detach(map) }
        let press = PlacedPress(inPlaceOf: try #require(coordinator.routeTrimMap.dragRecognizer), of: coordinator)
        map.addGestureRecognizer(press)
        let end = try #require(coordinator.routeTrimMap.endHandle)
        press.hold(at: map.convert(end.coordinate, toPointTo: map))
        await settle(until: "the press to take hold of the handle") { coordinator.routeTrimMap.held == .end }
        press.drag(to: map.convert(Fixture.ridgeRoute[3].clCoordinate, toPointTo: map))
        await settle(until: "the handle to follow the finger") { session.isTrimmed }
        let cut = session.endMeters
        #expect(!map.isScrollEnabled)

        press.takeAway()

        await settle(until: "the map to scroll again") { map.isScrollEnabled }
        #expect(session.endMeters == cut)
        #expect(coordinator.routeTrimMap.held == nil)
        #endif
    }

    @Test("a handle Undo puts back is let go, and the finger still on it cuts nothing more")
    func undoLetsGoOfAHeldHandle() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let (map, session) = await trimming(coordinator)
        defer { detach(map) }
        await session.reverse()
        // The observation is a hop behind.
        coordinator.applyRouteTrim(session, on: map)
        let end = try #require(coordinator.routeTrimMap.endHandle)
        let fourth = try #require(session.line?.route[3]).clCoordinate
        #expect(coordinator.beginRouteTrimDrag(at: map.convert(end.coordinate, toPointTo: map), in: map))
        coordinator.moveRouteTrimDrag(to: map.convert(fourth, toPointTo: map), in: map)
        #expect(session.isTrimmed, "precondition")

        await session.undo()
        coordinator.moveRouteTrimDrag(to: map.convert(fourth, toPointTo: map), in: map)

        #expect(session.steps == [.reverse])
        #expect(!session.isTrimmed)
        #expect(coordinator.routeTrimMap.held == nil)
        #expect(map.isScrollEnabled)
        #endif
    }

    /// Undoing a pause taken off the line's end moves the handle nowhere along
    /// the line, so the metres alone would not tell.
    @Test("a held handle is let go when Undo gives its end a pause back")
    func undoOfAnEndPauseLetsGoOfAHeldHandle() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        var route = Fixture.ridgeRoute
        route[1].boundary = .paused
        let (map, session) = await trimming(coordinator, route: route)
        defer { detach(map) }
        // Which puts the pause on the line's end.
        await session.reverse()
        let total = session.totalMeters
        session.takeOff(RouteCarriedEnds.Stretch(range: total...total, carriedMeters: 0), at: .end)
        #expect(session.isTrimmed, "precondition")
        coordinator.applyRouteTrim(session, on: map)
        let end = try #require(coordinator.routeTrimMap.endHandle)
        let third = try #require(session.line?.route[2]).clCoordinate
        #expect(coordinator.beginRouteTrimDrag(at: map.convert(end.coordinate, toPointTo: map), in: map))

        await session.undo()
        #expect(session.endMeters == total, "precondition: the handle stands as far along as it did")
        coordinator.moveRouteTrimDrag(to: map.convert(third, toPointTo: map), in: map)

        #expect(session.steps == [.reverse])
        #expect(!session.isTrimmed)
        #expect(coordinator.routeTrimMap.held == nil)
        #expect(map.isScrollEnabled)
        #endif
    }

    @Test("where the handles stand on one spot, a press takes the end")
    func aLoopsHandles() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let (map, _) = await trimming(coordinator, route: Fixture.loopRoute)
        defer { detach(map) }
        let start = try #require(coordinator.routeTrimMap.startHandle)

        let onBoth = map.convert(start.coordinate, toPointTo: map)

        #expect(coordinator.routeTrimHandle(at: onBoth, in: map) == .end)
        #endif
    }

    /// The two handles' views, on a map with nothing else on it.
    private func handleViews(
        of session: RouteTrimSession,
        by coordinator: MapView.Coordinator,
        on map: MKMapView
    ) throws -> (start: MKAnnotationView, end: MKAnnotationView) {
        coordinator.applyRouteTrim(session, on: map)
        let start = try #require(coordinator.routeTrimMap.startHandle)
        let end = try #require(coordinator.routeTrimMap.endHandle)
        return (
            try #require(coordinator.routeTrimHandleView(for: start, on: map)),
            try #require(coordinator.routeTrimHandleView(for: end, on: map))
        )
    }

    /// On a loop, where nothing but what they say tells the two apart.
    @Test("a handle says which end it is and how far along it stands, after VoiceOver's steps too")
    func aHandleSaysWhereItStands() async throws {
        let session = RouteTrimSession()
        await session.load(Fixture.loopRoute)
        let coordinator = MapView.Coordinator()
        let map = MKMapView()
        defer { coordinator.applyRouteTrim(nil, on: map) }
        let (start, end) = try handleViews(of: session, by: coordinator, on: map)
        let whole = HikeFormat.spokenLength(session.totalMeters)

        #expect(start.accessibilityLabel == "Start of route")
        #expect(start.accessibilityValue == HikeFormat.spokenLength(0))
        #expect(end.accessibilityLabel == "End of route")
        #expect(end.accessibilityValue == whole)

        // Enough steps for the figure to change however it is rounded.
        for _ in 0..<10 { end.accessibilityDecrement() }

        #expect(start.accessibilityValue == HikeFormat.spokenLength(0))
        #expect(end.accessibilityValue != whole)
        #expect(end.accessibilityValue == HikeFormat.spokenLength(session.endMeters))
    }

    @Test("the handles say they mark a stretch while they pick one out, and the route again after")
    func theHandlesSayWhatTheyPickOut() async throws {
        let session = RouteTrimSession()
        await session.load(Fixture.ridgeRoute)
        let coordinator = MapView.Coordinator()
        let map = MKMapView()
        defer { coordinator.applyRouteTrim(nil, on: map) }

        await session.beginStretch()
        let picking = try handleViews(of: session, by: coordinator, on: map)
        let handle = coordinator.routeTrimMap.endHandle

        #expect(picking.start.accessibilityLabel == "Start of stretch")
        #expect(picking.start.accessibilityValue == HikeFormat.spokenLength(session.startMeters))
        #expect(picking.end.accessibilityLabel == "End of stretch")
        #expect(picking.end.accessibilityValue == HikeFormat.spokenLength(session.endMeters))

        await session.endStretch()
        let after = try handleViews(of: session, by: coordinator, on: map)

        #expect(coordinator.routeTrimMap.endHandle !== handle, "a handle is named as its view is made")
        #expect(after.start.accessibilityLabel == "Start of route")
        #expect(after.end.accessibilityLabel == "End of route")
    }

    /// A hike trimmed before has less of a line on the map than a handle can
    /// be dragged over, so the visit draws the kept line itself.
    @Test("a hike trimmed before has its kept line drawn between the cuts")
    func theKeptLineIsDrawnWhereTheHikesIsNot() async throws {
        let coordinator = MapView.Coordinator()
        let whole = Fixture.ridgeRoute
        let total = try #require(RouteTrim.distances(along: whole).last)
        let sources = RouteEditSources(
            current: Array(whole.prefix(4)),
            saved: whole,
            raw: [],
            edit: RouteEdit(trim: 0...(total * 0.6))
        )
        let (map, session) = await trimming(coordinator, sources: sources)
        defer { detach(map) }

        #expect(session.drawsKeptLine)
        #expect(coordinator.routeTrimMap.keptPieces.count == 1, "a line never paused is one run")
        let kept = try #require(coordinator.routeTrimMap.keptPieces.first?.polyline)
        #expect(map.overlays.contains { $0 === kept })
        #expect(kept.pointCount == whole.count)
        let renderer = try #require(coordinator.mapView(map, rendererFor: kept) as? MKPolylineRenderer)
        #expect(renderer.strokeStart == 0)
        #expect(renderer.strokeEnd.isApproximatelyEqual(to: 0.6, absoluteTolerance: 0.01))

        session.move(.end, to: total * 0.8)
        await settle(until: "the kept line to follow its cut") { renderer.strokeEnd > 0.7 }
        #expect(renderer.strokeEnd.isApproximatelyEqual(to: 0.8, absoluteTolerance: 0.01))

        session.end()
        await settle(until: "the trim to leave the map") { coordinator.routeTrimMap.endHandle == nil }
        #expect(!map.overlays.contains { $0 === kept })
    }

    /// A pause is not trail, so the kept line is cut at one as the route is,
    /// and the paused leg between the runs is dotted as the route's is.
    @Test("a kept line with a pause in it is drawn run by run, with the pause dotted between")
    func theKeptLineKeepsItsPauses() async throws {
        let coordinator = MapView.Coordinator()
        var whole = Fixture.ridgeRoute
        let resumed = whole.count / 2
        whole[resumed].boundary = .paused
        let total = try #require(RouteTrim.distances(along: whole).last)
        let sources = RouteEditSources(
            current: Array(whole.prefix(resumed)),
            saved: whole,
            raw: [],
            edit: RouteEdit(trim: 0...(total * 0.3))
        )
        let (map, session) = await trimming(coordinator, route: whole, sources: sources)
        defer { detach(map) }

        let pieces = coordinator.routeTrimMap.keptPieces
        #expect(pieces.map(\.isPaused) == [false, false, true])
        #expect(pieces.map(\.polyline.pointCount) == [resumed, whole.count - resumed, 2])
        let renderers = try pieces.map { piece in
            try #require(coordinator.mapView(map, rendererFor: piece.polyline) as? MKPolylineRenderer)
        }
        #expect(renderers[2].lineDashPattern != nil, "the pause is dotted, as the route's own pauses are")
        #expect(renderers[0].lineDashPattern == nil)
        // The end cut stands inside the first run, so nothing after it is
        // drawn: neither the pause nor the run beyond.
        #expect(renderers[0].strokeEnd > 0 && renderers[0].strokeEnd < 1)
        #expect(renderers[1].alpha == 0)
        #expect(renderers[2].alpha == 0)

        session.move(.end, to: total)
        await settle(until: "the rest of the line to be drawn") { renderers[1].alpha == 1 }
        #expect(renderers[0].strokeEnd == 1)
        #expect(renderers[1].strokeEnd == 1)
        #expect(renderers[2].alpha == 1)
        #expect(renderers[2].strokeEnd == 1)
    }

    @Test("a hike whose own line is the kept one is not drawn over")
    func noKeptLineOverAnUneditedHike() async {
        let coordinator = MapView.Coordinator()
        let (map, session) = await trimming(coordinator)
        defer { detach(map) }

        #expect(!session.drawsKeptLine)
        #expect(coordinator.routeTrimMap.keptPieces.isEmpty)
        #expect(coordinator.routeTrimMap.staleCovers.isEmpty)
        #expect(coordinator.routeTrimMap.focus == nil)
    }

    @Test("the section being looked at is dashed over the line, and an answer changed covers the old one")
    func theSectionLookedAtIsPickedOut() async throws {
        let coordinator = MapView.Coordinator()
        let whole = Fixture.ridgeRoute
        let stretch = 1...3
        // The fixes, a little east of the saved line.
        let raw = whole.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude + 0.0001) }
        let assembly = RouteAssembly(
            pieces: [.kept(0...stretch.lowerBound), .check(7), .kept(stretch.upperBound...(whole.count - 1))],
            checks: [RouteCheck(id: 7, kind: .snapped, savedChoice: .matched, savedRange: stretch, rawRange: stretch)]
        )
        let sources = RouteEditSources(current: whole, saved: whole, raw: raw, edit: RouteEdit(assembly: assembly))
        let (map, session) = await trimming(coordinator, sources: sources)
        defer { detach(map) }
        #expect(coordinator.routeTrimMap.focus == nil, "nothing is picked out until the hiker looks")

        session.focus(onCheck: 7)
        await settle(until: "the section to be picked out") { coordinator.routeTrimMap.focus != nil }

        let focus = try #require(coordinator.routeTrimMap.focus)
        #expect(focus.pointCount == stretch.count)
        let renderer = try #require(coordinator.mapView(map, rendererFor: focus) as? MKPolylineRenderer)
        #expect(renderer.lineDashPattern == [3, 5])

        await session.choose(.gps, forCheck: 7)
        await settle(until: "the old stretch to be covered") { !coordinator.routeTrimMap.staleCovers.isEmpty }

        #expect(coordinator.routeTrimMap.staleCovers.map(\.pointCount) == [stretch.count])
        #expect(!coordinator.routeTrimMap.keptPieces.isEmpty, "the hike's own line there is no longer the kept one")
        let moved = try #require(coordinator.routeTrimMap.focus)
        #expect(moved !== focus, "the section is picked out where it is drawn now")
        #expect(map.overlays.contains { $0 === moved })
        #expect(!map.overlays.contains { $0 === focus })

        session.focus(onCheck: nil)
        await settle(until: "the section to be let go") { coordinator.routeTrimMap.focus == nil }
        #expect(!map.overlays.contains { $0 === moved })
    }
}
