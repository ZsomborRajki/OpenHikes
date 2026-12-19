//
//  MapCoordinatorTests+TrailDraftTracing.swift
//  OpenHikesTests
//
//  Drawing a route with a finger, against a real `MKMapView`: the button,
//  which gestures wait for which while the mode is on, and a stroke from
//  the first point under the finger to the route it leaves.
//
//  What is deliberately **not** here is a touch, for the reason
//  `MapCoordinatorTests+TrailDraftEditing` gives: touches are the touch
//  system's, and a hosted suite cannot make one. The recognizer turns a
//  gesture into the steps below, and these are the steps. That a second
//  finger fails it is `TrailMakerUITests+Drawing`'s, with real fingers.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing
#if canImport(UIKit)
import UIKit
#endif

// Points on a test map and the degrees it shows are numbers with no better
// name than themselves.
// swiftlint:disable no_magic_numbers

extension MapCoordinatorTests {
    private enum Sketch {
        static let center = CLLocationCoordinate2D(latitude: 47.7200, longitude: 12.8317)
        static let span: Double = 0.02
    }

    #if os(iOS)
    /// A map with the maker open over the sketch's ground.
    private func makerMap(
        _ coordinator: MapView.Coordinator,
        maker: TrailDraftController? = nil
    ) -> MKMapView {
        let map = makeMap(mapView(trailMaker: maker), coordinator)
        map.setRegion(
            MKCoordinateRegion(
                center: Sketch.center,
                span: MKCoordinateSpan(latitudeDelta: Sketch.span, longitudeDelta: Sketch.span)
            ),
            animated: false
        )
        (maker ?? trailMaker).setEditing(true)
        return map
    }

    /// A finger drawn straight up the middle of the map.
    private func drawUpTheMiddle(_ coordinator: MapView.Coordinator, on map: MKMapView) {
        let x = map.bounds.midX
        coordinator.beginTraceStroke(at: CGPoint(x: x, y: 500), on: map)
        for y in stride(from: 480, through: 200, by: -20) {
            coordinator.extendTraceStroke(to: CGPoint(x: x, y: CGFloat(y)), on: map)
        }
        coordinator.endTraceStroke(on: map)
    }
    #endif

    // MARK: The button

    @Test("the draw button is offered in the maker and nowhere else")
    func drawButtonFollowsTheMaker() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let glass = try #require(coordinator.traceMap.glass)
        let button = try #require(coordinator.traceMap.button)
        #expect(glass.isHidden)
        #expect(button.accessibilityLabel == "Draw Route")
        #expect(button.accessibilityIdentifier == "map-draw-route-button")

        trailMaker.setEditing(true)
        await settle(until: "the button to come up") { !glass.isHidden && glass.isUserInteractionEnabled }

        trailMaker.setEditing(false)
        await settle(until: "the button to step aside") { !glass.isUserInteractionEnabled }
        #endif
    }

    @Test("the draw button stands where the record button does, on the credit line")
    func drawButtonTakesTheRecordButtonsPlace() throws {
        #if os(iOS)
        trailMaker.setHostScreenPresent(false)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trailDraftControls)
        let record = try #require(pill.recordButton)
        let credit = try #require(coordinator.attributionView)
        let glass = try #require(coordinator.traceMap.glass)
        map.setNeedsLayout()
        map.layoutIfNeeded()

        let recordFrame = record.convert(record.bounds, to: map)
        let drawFrame = glass.convert(glass.bounds, to: map)

        #expect(drawFrame.minX.isApproximatelyEqual(to: recordFrame.minX, absoluteTolerance: 1))
        #expect(drawFrame.maxY.isApproximatelyEqual(to: recordFrame.maxY, absoluteTolerance: 1))
        #expect(
            (credit.frame.minY - drawFrame.maxY).isApproximatelyEqual(
                to: MapView.creditLineSpacing,
                absoluteTolerance: 1
            )
        )
        #endif
    }

    @Test("a tap on the draw button turns drawing on, and says so")
    func drawButtonTogglesDrawing() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let button = try #require(coordinator.traceMap.button)

        button.sendActions(for: .primaryActionTriggered)

        #expect(trailMaker.tracing.isOn)
        await settle(until: "the button to read as selected") { button.accessibilityTraits.contains(.selected) }

        button.sendActions(for: .primaryActionTriggered)
        #expect(!trailMaker.tracing.isOn)
        await settle(until: "the button to read as off") { !button.accessibilityTraits.contains(.selected) }
        #endif
    }

    @Test("a tap without the subscription asks for the paywall and leaves the map as it was")
    func drawButtonAsksForThePaywall() throws {
        #if os(iOS)
        let maker = TrailDraftController(tracing: TrailDraftTracing { .notEntitled })
        var asks = 0
        maker.tracing.onUnlockRequested { asks += 1 }
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator, maker: maker)
        defer { detach(map) }
        let button = try #require(coordinator.traceMap.button)

        button.sendActions(for: .primaryActionTriggered)

        #expect(asks == 1)
        #expect(!maker.tracing.isOn)
        #expect(coordinator.traceMap.drawRecognizer?.isEnabled == false)
        #expect(!coordinator.mayBeginTraceStroke(at: CGPoint(x: map.bounds.midX, y: 300), in: map))
        #endif
    }

    // MARK: The mode

    @Test("the finger draws only while drawing is on, and the map keeps its own gestures")
    func drawingIsTheSwitchs() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let draw = try #require(coordinator.traceMap.drawRecognizer)
        let spot = CGPoint(x: map.bounds.midX, y: 300)
        #expect(!draw.isEnabled)
        #expect(!coordinator.mayBeginTraceStroke(at: spot, in: map))

        trailMaker.tracing.toggle()
        await settle(until: "the finger to draw") { draw.isEnabled }
        #expect(coordinator.mayBeginTraceStroke(at: spot, in: map))
        // Nothing of the map's is switched off for it: two fingers are
        // MapKit's as they always were.
        #expect(map.isScrollEnabled)
        #expect(map.isZoomEnabled)

        trailMaker.tracing.toggle()
        await settle(until: "the finger to pan again") { !draw.isEnabled }
        #expect(!coordinator.mayBeginTraceStroke(at: spot, in: map))
        #endif
    }

    @Test("closing the maker with drawing on gives the finger back to the map")
    func closingTheMakerEndsDrawing() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let draw = try #require(coordinator.traceMap.drawRecognizer)
        trailMaker.tracing.toggle()
        await settle(until: "the finger to draw") { draw.isEnabled }
        coordinator.beginTraceStroke(at: CGPoint(x: 200, y: 400), on: map)

        trailMaker.setEditing(false)

        await settle(until: "the finger to pan again") { !draw.isEnabled }
        #expect(!trailMaker.tracing.isOn)
        #expect(coordinator.traceMap.points.isEmpty, "a stroke under the finger went with the mode")
        #endif
    }

    /// What makes one finger a stroke and never also a pan: MapKit's
    /// recognizers wait for the stroke's to fail, and this map's own do not,
    /// or the press that drops a pin could never begin.
    @Test("the map's own gestures wait for the stroke, and the maker's presses do not")
    func mapGesturesWaitForTheStroke() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let draw = try #require(coordinator.traceMap.drawRecognizer)
        // One of MapKit's is on the map or in it and answers to MapKit.
        let mapKits = UIPanGestureRecognizer()
        let inside = UIView()
        map.addSubview(inside)
        inside.addGestureRecognizer(mapKits)
        // And one above the map, the system's or a sheet's, is neither's.
        let above = UIPanGestureRecognizer()
        let window = UIView()
        window.addGestureRecognizer(above)
        let press = try #require(map.gestureRecognizers?.first { $0 is TrailDraftPinDropRecognizer })
        let tap = try #require(coordinator.routeTapRecognizer)

        #expect(coordinator.gestureRecognizer(draw, shouldBeRequiredToFailBy: mapKits))
        #expect(!coordinator.gestureRecognizer(draw, shouldBeRequiredToFailBy: above))
        #expect(!coordinator.gestureRecognizer(draw, shouldBeRequiredToFailBy: press))
        #expect(!coordinator.gestureRecognizer(draw, shouldBeRequiredToFailBy: tap))
        // And nothing waits for any other recognizer of this map's.
        #expect(!coordinator.gestureRecognizer(tap, shouldBeRequiredToFailBy: mapKits))
        // It asks where it may begin itself, as the finger comes down, so
        // the delegate's answer is never the one that stops it.
        #expect(coordinator.gestureRecognizerShouldBegin(draw))
        #endif
    }

    /// A second finger, or a call arriving mid-stroke: the line under the
    /// finger is wiped and nothing of it reaches the route, which has no
    /// undo to take it back with.
    @Test("a stroke that was given up leaves nothing on the map or the route")
    func givenUpStrokeLeavesNothing() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let draw = try #require(coordinator.traceMap.drawRecognizer)
        trailMaker.tracing.toggle()
        await settle(until: "the finger to draw") { draw.isEnabled }
        let x = map.bounds.midX

        coordinator.takeTraceStep(.began(CGPoint(x: x, y: 500)), on: map)
        coordinator.takeTraceStep(.moved(CGPoint(x: x, y: 300)), on: map)
        #expect(coordinator.isTracingStroke)
        coordinator.takeTraceStep(.gaveUp, on: map)

        #expect(!coordinator.isTracingStroke)
        #expect(coordinator.traceMap.points.isEmpty)
        #expect(trailMaker.tracing.pending.isEmpty)
        #expect(trailMaker.draft.waypoints.isEmpty)
        #endif
    }

    @Test("a stroke the finger lifted from is on the route")
    func liftedStrokeIsOnTheRoute() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let draw = try #require(coordinator.traceMap.drawRecognizer)
        trailMaker.tracing.toggle()
        await settle(until: "the finger to draw") { draw.isEnabled }
        let x = map.bounds.midX

        coordinator.takeTraceStep(.began(CGPoint(x: x, y: 500)), on: map)
        coordinator.takeTraceStep(.moved(CGPoint(x: x, y: 350)), on: map)
        coordinator.takeTraceStep(.ended(CGPoint(x: x, y: 200)), on: map)

        #expect(coordinator.traceMap.points.isEmpty)
        #expect(trailMaker.draft.waypoints.count == 2)
        #endif
    }

    @Test("a finger that is drawing drops no pin and takes hold of no stop")
    func strokeKeepsThePressesOut() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let press = try #require(map.gestureRecognizers?.first { $0 is TrailDraftPinDropRecognizer })
        let draw = try #require(coordinator.traceMap.drawRecognizer)
        trailMaker.tracing.toggle()
        await settle(until: "the finger to draw") { draw.isEnabled }
        #expect(!coordinator.isTracingStroke)

        coordinator.beginTraceStroke(at: CGPoint(x: 200, y: 400), on: map)
        coordinator.extendTraceStroke(to: CGPoint(x: 200, y: 360), on: map)

        #expect(coordinator.isTracingStroke)
        #expect(!coordinator.gestureRecognizerShouldBegin(press))
        coordinator.clearTraceStroke()
        #expect(!coordinator.isTracingStroke)
        #endif
    }

    @Test("a stroke does not begin on the draw button")
    func strokeDoesNotBeginOnTheButton() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let glass = try #require(coordinator.traceMap.glass)
        trailMaker.tracing.toggle()
        await settle(until: "the button to come up") { !glass.isHidden && glass.isUserInteractionEnabled }
        map.setNeedsLayout()
        map.layoutIfNeeded()
        let frame = glass.convert(glass.bounds, to: map)

        #expect(!coordinator.mayBeginTraceStroke(at: CGPoint(x: frame.midX, y: frame.midY), in: map))
        #endif
    }

    // MARK: The stroke

    @Test("a line drawn on an empty map fills the start and the destination")
    func strokeFillsTheRoute() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        trailMaker.tracing.toggle()
        let from = map.convert(CGPoint(x: map.bounds.midX, y: 500), toCoordinateFrom: map)
        let to = map.convert(CGPoint(x: map.bounds.midX, y: 200), toCoordinateFrom: map)

        drawUpTheMiddle(coordinator, on: map)

        #expect(coordinator.traceMap.points.isEmpty, "the finger's line is the route's from here")
        #expect(trailMaker.draft.waypoints.count == 2, "on the route as the finger lifts")
        await settle(until: "the drawn line to settle") { trailMaker.tracing.pending.isEmpty }
        let start = try #require(trailMaker.draft.waypoints.first)
        let end = try #require(trailMaker.draft.waypoints.last)
        #expect(start.latitude.isApproximatelyEqual(to: from.latitude, absoluteTolerance: 0.0001))
        #expect(end.latitude.isApproximatelyEqual(to: to.latitude, absoluteTolerance: 0.0001))
        #expect(trailMaker.draft.canBeSaved)
        await settle(until: "the route's pins to reach the map") { coordinator.trailDraftAnnotations.count == 2 }
        #endif
    }

    @Test("a finger that barely moved draws nothing")
    func slipDrawsNothing() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        trailMaker.tracing.toggle()

        coordinator.beginTraceStroke(at: CGPoint(x: 200, y: 400), on: map)
        coordinator.extendTraceStroke(to: CGPoint(x: 204, y: 403), on: map)
        coordinator.endTraceStroke(on: map)

        #expect(trailMaker.tracing.pending.isEmpty)
        #expect(trailMaker.draft.waypoints.isEmpty)
        #endif
    }

    @Test("a line whose paths are not found yet is the route's own leg, dashed until they are")
    func heldLineIsDrawnDashed() async throws {
        #if os(iOS)
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = TrailDraftController(tracing: TrailDraftTracing(tracer: tracer))
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator, maker: maker)
        defer { detach(map) }
        maker.tracing.toggle()

        drawUpTheMiddle(coordinator, on: map)
        #expect(maker.draft.legs.map(\.snap) == [.routing])
        await settle(until: "the waiting leg to reach the map") { coordinator.trailDraftOverlays.count == 1 }

        let held = try #require(coordinator.trailDraftOverlays.first)
        let dashed = try #require(coordinator.mapView(map, rendererFor: held) as? MKPolylineRenderer)
        #expect(dashed.lineDashPattern?.isEmpty == false)
        // The finger's line, and not the straight line between its ends.
        #expect(held.pointCount > 2)

        tracer.release()
        await settle(until: "the line's paths to be found") { maker.tracing.pending.isEmpty }
        await settle(until: "the settled leg to replace the waiting one") {
            coordinator.trailDraftOverlays.count == 1 && coordinator.trailDraftOverlays.first !== held
        }
        #expect(maker.draft.waypoints.count == 2)
        #expect(!map.overlays.contains { $0 === held })
        #endif
    }

    @Test("a finger reaches further across the ground the further out the map is")
    func reachFollowsTheZoom() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makerMap(coordinator)
        defer { detach(map) }
        let points = [CGPoint(x: 100, y: 300), CGPoint(x: 280, y: 520)]

        let near = MapView.Coordinator.traceReachMeters(around: points, on: map)
        map.setRegion(
            MKCoordinateRegion(center: Sketch.center, span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)),
            animated: false
        )
        let far = MapView.Coordinator.traceReachMeters(around: points, on: map)

        #expect(near > 0)
        #expect(far > near * 5)
        // And the width is the one the points are worth on this map.
        let across = RouteGeometry.distanceMeters(
            from: map.convert(CGPoint(x: 0, y: 410), toCoordinateFrom: map),
            to: map.convert(CGPoint(x: map.bounds.width, y: 410), toCoordinateFrom: map)
        )
        let expected = across * MapView.Coordinator.traceReachPoints / map.bounds.width
        #expect(far.isApproximatelyEqual(to: expected, relativeTolerance: 0.02))
        #endif
    }
}

// swiftlint:enable no_magic_numbers
