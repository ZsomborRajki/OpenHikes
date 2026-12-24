//
//  MapCoordinatorTests+Commands.swift
//  OpenHikesTests
//
//  The one-shot commands the app sends the map. Each is a counter on
//  `MapController` that `MapView.Coordinator` observes.
//
//  `withObservationTracking` fires once, inside the `willSet` of the mutation,
//  where reading tracked state is documented as unsupported. So the observer
//  arms again from a `Task` afterwards, and two bumps in one turn make one
//  notification. The *effect* has to survive that, with the newest payload and
//  the observer still armed.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

extension MapCoordinatorTests {
    /// Following is a plain synchronous property, where the other commands
    /// animate the viewport. The third command, a turn later, shows that the
    /// observer outlived the pair.
    @Test("two commands in one turn still reach the map, and don't end the observation")
    func coalescedCommandsKeepTheirEffect() async {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)
        map.setUserTrackingMode(.none, animated: false)

        mapController.followUser()
        mapController.followUser()
        await settle()
        #expect(map.userTrackingMode == .follow, "the coalesced notification still has to move the map")

        map.setUserTrackingMode(.none, animated: false)
        mapController.followUser()
        await settle()
        #expect(
            map.userTrackingMode == .follow,
            "re-arming happens with no suspension after the command, so the next one is still heard"
        )
    }

    /// The coordinator reads `region` when its task runs, not when the
    /// notification fires.
    @Test("two regions in one turn converge on the last")
    func coalescedRegionsUseTheNewestPayload() async {
        let coordinator = MapView.Coordinator()
        let view = mapView()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        mapController.show(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86),
            latitudinalMeters: 4000,
            longitudinalMeters: 4000
        ))
        mapController.show(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 40.71, longitude: -74.00),
            latitudinalMeters: 4000,
            longitudinalMeters: 4000
        ))
        await settle()

        #expect(
            map.region.center.latitude.isApproximatelyEqual(to: 40.71, absoluteTolerance: 0.05),
            "the newest region is the one the user asked for"
        )
        #expect(map.region.center.longitude.isApproximatelyEqual(to: -74.00, absoluteTolerance: 0.05))
    }

    /// A screen that asks for the fit once, as it opens, can ask before its
    /// hike's line has been read. The location source is a stub, because a
    /// first fix would move a map with no route on it.
    @Test("a route asked for before it is drawn is framed as it is drawn")
    func aFitAskedForTooEarlyIsNotLost() async throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(locationManager: LocationManager(manager: DormantLocationSource()))
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)
        let elsewhere = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 40.71, longitude: -74.00),
            latitudinalMeters: 4000,
            longitudinalMeters: 4000
        )
        map.setRegion(elsewhere, animated: false)

        mapController.fitToRoute()
        await settle()
        #expect(coordinator.routeOverlay == nil, "precondition: there was no line to frame")

        mapView(route: Self.route()).update(map, coordinator)
        let line = try #require(coordinator.routeOverlay)
        await settle(until: "the line is framed") {
            map.visibleMapRect.contains(line.boundingMapRect)
        }
    }

    /// The route is in the Alps and not on the fixture's usual ridge near
    /// Cupertino, because `.follow` moves the map to the simulator's user, in
    /// San Francisco, 0.45° from there. Ten degrees away, a center near the
    /// route can only be a route fit.
    @Test("a run of one command leaves the others alone")
    func coalescingDoesNotCrossCommands() async {
        let alpineRoute = Self.route(coordinates: (0..<6).map { step in
            RouteCoordinate(
                latitude: 47.63 + Double(step) * 0.01,
                longitude: 12.86,
                elevation: 600 + Double(step) * 20
            )
        })
        let coordinator = MapView.Coordinator()
        let view = mapView(route: alpineRoute)
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        let elsewhere = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 40.71, longitude: -74.00),
            latitudinalMeters: 4000,
            longitudinalMeters: 4000
        )
        map.setRegion(elsewhere, animated: false)
        map.setUserTrackingMode(.none, animated: false)

        mapController.followUser()
        mapController.followUser()
        // The command's own visible effect, so that the region is read at a
        // defined moment.
        await settle(until: "the follow command reaches the map") {
            map.userTrackingMode == .follow
        }

        #expect(map.userTrackingMode == .follow)
        #expect(
            abs(map.region.center.latitude - 47.63) > 0.5,
            "following the user must not have re-fitted the route"
        )
    }
}
