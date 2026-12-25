//
//  MapCoordinatorTests+Recentering.swift
//  OpenHikesTests
//
//  Who owns the viewport, and for how long: the user's first location fix, a
//  selected route, or a UI-test launch that names where the map starts
//  (`--ui-test-map-start`).
//
//  The fix gets one chance and a route outranks it. That chance is spent by
//  the fix *arriving*, not by the map moving, or closing the trail would hand
//  the next fix a recenter nobody asked for. A launch's start takes the one
//  chance ahead of any fix.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import RealModule
import SwiftUI
import Testing

extension MapCoordinatorTests {
    /// The map centres on the user's first fix — once. A second fix a second
    /// later must not drag the map back while they're panning it.
    @Test("the first fix centres the map, and only the first")
    func firstFixCentersOnce() async {
        let coordinator = MapView.Coordinator()
        let view = mapView()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        locationManager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [CLLocation(latitude: 47.6300, longitude: 12.8600)]
        )
        // Waits for the region, not just for the flag: `centerOnUser` sets
        // `hasHandledFirstFix` and then calls `setRegion(_:animated: true)`,
        // so the map can still be moving when the flag is already true.
        // Capturing `centered` mid-animation would make the comparison below
        // fail for a reason that has nothing to do with the second fix.
        await settleDelegateHop(until: "the first fix to centre the map") {
            coordinator.hasHandledFirstFix
                && map.region.center.latitude.isApproximatelyEqual(to: 47.6300, absoluteTolerance: Self.centerTolerance)
        }
        #expect(coordinator.hasHandledFirstFix)
        let centered = map.region.center.latitude

        locationManager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [CLLocation(latitude: 47.6400, longitude: 12.8600)]
        )
        await settleDelegateHop(until: "the second fix to be published") {
            locationManager.coordinate?.latitude == 47.6400
        }

        #expect(locationManager.coordinate?.latitude == 47.6400, "precondition: the second fix was published")
        #expect(map.region.center.latitude == centered, "a later fix must not drag the map back")
    }

    /// A recording opened before the phone has a fix has the map follow already.
    @Test("the first fix leaves a map following that already follows")
    func firstFixKeepsAMapFollowing() async {
        let coordinator = MapView.Coordinator()
        let view = mapView(base: .system(.standard))
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)
        map.setUserTrackingMode(.follow, animated: false)
        #expect(map.userTrackingMode == .follow, "precondition: the map follows before any fix")

        publishFix(latitude: 47.6300)
        await settleDelegateHop(until: "the first fix to reach the coordinator") {
            coordinator.hasHandledFirstFix
        }

        #expect(map.userTrackingMode == .follow)
    }

    /// *Places Nearby*, opened before the phone has a fix, frames the map for
    /// the walk's own and leaves it where the hiker has moved it.
    @Test("the first fix leaves the map to a places screen")
    func firstFixLeavesTheMapToAPlacesScreen() async {
        let coordinator = MapView.Coordinator()
        let view = mapView(base: .system(.standard))
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)
        placePins.around.attach(TrailPlacesAround.Handlers(
            select: { _ in /* not asked */ },
            searchArea: { /* not asked */ },
            dropPin: { _ in /* not asked */ }
        ))
        let before = map.region.center.latitude
        #expect(map.userTrackingMode == .none, "precondition: the map is not following")

        publishFix(latitude: 47.6300)
        await settleDelegateHop(until: "the first fix to reach the coordinator") {
            coordinator.hasHandledFirstFix
        }

        #expect(map.region.center.latitude == before)
    }

    /// Every later fix would wake the coordinator to do nothing, for the rest
    /// of the launch. Seen by handing the chance back: a coordinator still
    /// watching would spend it on the next fix.
    @Test("the first fix is the last one the map wakes for")
    func laterFixesDoNotWakeTheMap() async {
        let coordinator = MapView.Coordinator()
        let view = mapView()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)
        view.update(map, coordinator)
        #expect(locationManager.coordinate == nil, "precondition: the map is up before any fix")

        publishFix(latitude: 47.6300)
        await settleDelegateHop(until: "the first fix to reach the coordinator") {
            coordinator.hasHandledFirstFix
        }

        await expectNextFixIgnored(by: coordinator, of: view, on: map)
    }

    /// A map built again comes with a new coordinator, to a feed that has its
    /// first fix already.
    @Test("a map built again centres on the fix there is, and wakes for no other")
    func aRebuiltMapCentersOnce() async {
        publishFix(latitude: 47.6300)
        #expect(locationManager.coordinate?.latitude == 47.6300, "precondition: the fix came before the map")

        let coordinator = MapView.Coordinator()
        let view = mapView()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        #expect(coordinator.hasHandledFirstFix)
        await settleDelegateHop(until: "the known fix to centre the map") {
            map.region.center.latitude.isApproximatelyEqual(to: 47.6300, absoluteTolerance: Self.centerTolerance)
        }

        await expectNextFixIgnored(by: coordinator, of: view, on: map)
    }

    /// Where the fixes of the tests about waking lie, and the one that must wake
    /// nothing.
    private static let fixLongitude = 12.8600
    private static let laterFixLatitude = 47.6400

    private func publishFix(latitude: CLLocationDegrees) {
        locationManager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [CLLocation(latitude: latitude, longitude: Self.fixLongitude)]
        )
    }

    /// Hands `coordinator` its one chance back, publishes a fix, and expects
    /// the chance to be there still once an observer of the same fix has woken.
    private func expectNextFixIgnored(
        by coordinator: MapView.Coordinator,
        of view: MapView,
        on map: MKMapView
    ) async {
        coordinator.hasHandledFirstFix = false
        view.update(map, coordinator)
        let witness = ObservationCounter { [locationManager] in _ = locationManager.coordinate }

        publishFix(latitude: Self.laterFixLatitude)
        await settleDelegateHop(until: "the next fix to wake whoever still watches") { witness.count > 0 }
        // The two wakes are queued in no given order, so one round more.
        await settle()

        #expect(!coordinator.hasHandledFirstFix, "the coordinator must not be watching for a second fix")
    }

    /// So a community scenario looks at the same place whatever location
    /// permission the simulator has.
    @Test("a launch's map start frames the map, and spends the first fix")
    func launchMapStartStandsInForTheFirstFix() async {
        let coordinator = MapView.Coordinator()
        coordinator.launchMapStart = CLLocationCoordinate2D(latitude: 47.6300, longitude: 12.8600)
        let view = mapView()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        #expect(coordinator.hasHandledFirstFix, "the start is handled as the first fix, before any fix arrives")
        await settleDelegateHop(until: "the start to frame the map") {
            map.region.center.latitude.isApproximatelyEqual(to: 47.6300, absoluteTolerance: Self.centerTolerance)
        }
        let started = map.region.center.latitude

        locationManager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [CLLocation(latitude: 47.6400, longitude: 12.8600)]
        )
        await settleDelegateHop(until: "the fix to be published") {
            locationManager.coordinate?.latitude == 47.6400
        }
        await settle()

        #expect(locationManager.coordinate?.latitude == 47.6400, "precondition: the fix was published")
        #expect(map.region.center.latitude == started, "a fix after the start must not move the map")
    }

    /// The start is framed in the coordinator's first `update`, which can
    /// come before SwiftUI has given the map a size, and every other map in
    /// this suite is sized first. MapKit holds a region asked for on a map
    /// with no size and applies it once the map has one, so the start comes
    /// out framed as it is on a map sized first: the span a fix gets.
    @Test("a start asked for before the map has a size is framed as on a sized map")
    func launchMapStartBeforeTheMapHasASize() async {
        let start = CLLocationCoordinate2D(latitude: 47.6300, longitude: 12.8600)
        let sizedCoordinator = MapView.Coordinator()
        sizedCoordinator.launchMapStart = start
        let sizedView = mapView()
        let sized = makeMap(sizedView, sizedCoordinator)
        defer { detach(sized) }
        sizedView.update(sized, sizedCoordinator)

        let coordinator = MapView.Coordinator()
        coordinator.launchMapStart = start
        let view = mapView()
        let map = view.makeMapView(coordinator)
        defer { detach(map) }
        #expect(map.bounds.isEmpty, "precondition: the map has no size at its first update")
        view.update(map, coordinator)
        map.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        map.layoutIfNeeded()

        await settleDelegateHop(until: "both maps to frame the start alike") {
            map.region.center.latitude.isApproximatelyEqual(to: start.latitude, absoluteTolerance: Self.centerTolerance)
                && Self.framesAlike(map.region, sized.region)
        }
        #expect(
            Self.framesAlike(map.region, sized.region),
            "a start asked for before the map had a size must land at the span a sized map gives it"
        )
    }

    /// Whether two regions show the same piece of map: centres within the
    /// suite's tolerance, and spans within about a metre.
    private static func framesAlike(_ region: MKCoordinateRegion, _ other: MKCoordinateRegion) -> Bool {
        let spanTolerance = 0.00001
        return region.center.latitude.isApproximatelyEqual(
            to: other.center.latitude, absoluteTolerance: centerTolerance
        ) && region.center.longitude.isApproximatelyEqual(
            to: other.center.longitude, absoluteTolerance: centerTolerance
        ) && region.span.latitudeDelta.isApproximatelyEqual(
            to: other.span.latitudeDelta, absoluteTolerance: spanTolerance
        ) && region.span.longitudeDelta.isApproximatelyEqual(
            to: other.span.longitudeDelta, absoluteTolerance: spanTolerance
        )
    }

    /// A selected route owns the viewport. Centring on the user as well would
    /// yank the map off the trail the moment a fix arrives.
    @Test("a fix doesn't recentre while a route is selected")
    func routeOwnsTheViewport() async {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        locationManager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [CLLocation(latitude: 47.6300, longitude: 12.8600)]
        )
        // The wait is the first half of the assertion: the coordinator has to
        // *see* the fix — and record it — even though it must not act on it.
        await settle(until: "the first fix to reach the coordinator") {
            coordinator.hasHandledFirstFix
        }

        // Stated as a distance from the fix rather than as "the region didn't
        // change": fitting the route is animated, so the region is still
        // moving here — towards the trail near 37.33, and never towards
        // Austria.
        #expect(
            abs(map.region.center.latitude - 47.6300) > Self.centerTolerance,
            "the route decides what's on screen"
        )
    }

    /// Saved instead of spent, it would let the next fix pull the map away a
    /// second after the trail was closed.
    @Test("deselecting a route doesn't arm the next fix to recentre")
    func deselectingARouteDoesNotArmARecenter() async {
        let coordinator = MapView.Coordinator()
        let selected = mapView(route: Self.route())
        let map = makeMap(selected, coordinator)
        defer { detach(map) }
        selected.update(map, coordinator)

        locationManager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [CLLocation(latitude: 47.6300, longitude: 12.8600)]
        )
        await settle(until: "the first fix to reach the coordinator") {
            coordinator.hasHandledFirstFix
        }

        // Deselecting drops the line but leaves the viewport where the user
        // was looking — which is the framing the assertion below defends.
        mapView().update(map, coordinator)
        #expect(coordinator.routeID == nil, "precondition: the route was deselected")

        locationManager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [CLLocation(latitude: 47.6400, longitude: 12.8600)]
        )
        await settleDelegateHop(until: "the second fix to be published") {
            locationManager.coordinate?.latitude == 47.6400
        }
        // Publishing is only half of it: the coordinator sees the fix one
        // main-actor hop later, and it is what it does there that is on trial.
        await settle()

        #expect(locationManager.coordinate?.latitude == 47.6400, "precondition: the second fix was published")
        #expect(
            abs(map.region.center.latitude - 47.6400) > Self.centerTolerance,
            "a fix after deselection must not pull the map onto the user"
        )
    }
}
