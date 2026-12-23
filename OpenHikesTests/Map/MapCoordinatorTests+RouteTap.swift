//
//  MapCoordinatorTests+RouteTap.swift
//  OpenHikesTests
//
//  The one recognizer that answers for the hiker's line and the shared hikes':
//  what it refuses to answer for, and that the hiker's own line, drawn on top,
//  wins where both are under the thumb. `RouteHitTestTests` has the geometry.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

extension MapCoordinatorTests {
    /// Numbers that frame `Fixture.ridgeRoute`, a straight line due north near
    /// Cupertino, and lay a shared hike's line over it.
    private enum Ridge {
        static let latitude: Double = 37.3350
        static let longitude: Double = -122.0300
        /// Wide enough for the whole route to be on screen at `makeMap`'s
        /// size.
        static let span: Double = 0.05
        /// Well outside a fingertip of the line at that span, and still on
        /// screen.
        static let wellAwayLongitude: Double = -122.0200
    }

    private static func ridgeRegion() -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: Ridge.latitude, longitude: Ridge.longitude),
            span: MKCoordinateSpan(latitudeDelta: Ridge.span, longitudeDelta: Ridge.span)
        )
    }

    /// The map looking at the hiker's route. The camera is set by hand,
    /// because the fit `update` asks for is animated and a screen point read
    /// before it lands would be wrong.
    private func mapShowingTheRidge(
        _ coordinator: MapView.Coordinator,
        community: CommunityBrowser = CommunityBrowser(transport: nil, blockList: .scratch())
    ) -> MKMapView {
        let view = mapView(route: Self.route(), community: community)
        let map = makeMap(view, coordinator)
        view.update(map, coordinator)
        map.setRegion(Self.ridgeRegion(), animated: false)
        return map
    }

    private func pointOnTheRidge(in map: MKMapView) -> CGPoint {
        map.convert(
            CLLocationCoordinate2D(latitude: Ridge.latitude, longitude: Ridge.longitude),
            toPointTo: map
        )
    }

    // MARK: - The recognizer

    /// MapKit hit-tests annotations and never overlays.
    @Test("building the map installs the tap recognizer once")
    func theTapRecognizerIsInstalledOnce() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let installed = map.gestureRecognizers?.filter { $0 === coordinator.routeTapRecognizer }
        #expect(installed?.count == 1)
        #endif
    }

    /// `cancelsTouchesInView` is true by default, and would cancel the touch in
    /// the view under every tap, hit or miss, a photo pin's callout included.
    /// Only `PhotoUITests.testOpensTheGalleryFromAPhotoPinOnTheMap` notices too.
    @Test("the tap recognizer never consumes a touch")
    func theTapRecognizerObservesOnly() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let recognizer = try #require(coordinator.routeTapRecognizer)
        #expect(!recognizer.cancelsTouchesInView, "a callout under the tap has to keep its touch")
        #expect(!recognizer.delaysTouchesEnded, "nothing here needs to arrive before the view's own touch")
        #endif
    }

    /// Every recognizer on the map may recognize alongside the others, so a
    /// press long enough to drop a pin would also be a tap once the finger
    /// lifted, and would close the card it had opened.
    @Test("the tap waits for the press that drops a pin")
    func theTapWaitsForThePinDrop() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let tap = try #require(coordinator.routeTapRecognizer)
        let press = try #require(map.gestureRecognizers?.first { $0 is TrailDraftPinDropRecognizer })
        #expect(coordinator.gestureRecognizer(tap, shouldRequireFailureOf: press))
        // Only the tap waits. If the press waited too, neither could begin.
        #expect(!coordinator.gestureRecognizer(press, shouldRequireFailureOf: tap))
        #endif
    }

    // MARK: - The hiker's own line

    @Test("a tap on the drawn route finds it")
    func aTapOnTheDrawnRouteFindsIt() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = mapShowingTheRidge(coordinator)
        defer { detach(map) }

        #expect(coordinator.routeTapTarget(at: pointOnTheRidge(in: map), in: map) == .drawnRoute)
        #endif
    }

    @Test("a tap away from the drawn route finds nothing")
    func aTapAwayFromTheDrawnRouteFindsNothing() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = mapShowingTheRidge(coordinator)
        defer { detach(map) }
        let wellAway = map.convert(
            CLLocationCoordinate2D(latitude: Ridge.latitude, longitude: Ridge.wellAwayLongitude),
            toPointTo: map
        )

        #expect(coordinator.routeTapTarget(at: wellAway, in: map) == nil)
        #endif
    }

    @Test("a tap finds nothing when no route is drawn")
    func aTapFindsNothingWithoutARoute() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        map.setRegion(Self.ridgeRegion(), animated: false)

        #expect(coordinator.routeTapTarget(at: pointOnTheRidge(in: map), in: map) == nil)
        #endif
    }

    /// The line a tap is measured against has to go with the drawn one, or the
    /// hike stays tappable along a line nobody can see.
    @Test("a deselected route stops being tappable")
    func aDeselectedRouteIsNotTappable() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = mapShowingTheRidge(coordinator)
        defer { detach(map) }
        let onTheLine = pointOnTheRidge(in: map)
        #expect(coordinator.routeTapTarget(at: onTheLine, in: map) == .drawnRoute)

        mapView(route: nil).update(map, coordinator)

        #expect(coordinator.routeOverlay == nil)
        #expect(coordinator.routeTapTarget(at: onTheLine, in: map) == nil)
        #endif
    }

    // MARK: - When both are under the thumb

    @Test("the hiker's own line wins over a shared one under the same thumb")
    func theDrawnRouteWinsOverASharedLine() async {
        #if os(iOS)
        let browser = await Self.browserWithRidgeLine()
        let coordinator = MapView.Coordinator()
        let map = mapShowingTheRidge(coordinator, community: browser)
        defer { detach(map) }
        await settle(until: "the shared hike's line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }
        map.setRegion(Self.ridgeRegion(), animated: false)
        let onBoth = pointOnTheRidge(in: map)
        #expect(
            coordinator.communityListing(forTapAt: onBoth, in: map)?.id == "ridge",
            "the shared line has to be under the thumb too, or this proves nothing"
        )

        #expect(coordinator.routeTapTarget(at: onBoth, in: map) == .drawnRoute)
        #endif
    }

    /// Or the case above would pass with the shared line out of reach.
    @Test("a shared line is still reachable where no route of the hiker's is drawn")
    func aSharedLineIsReachableWithoutADrawnRoute() async {
        #if os(iOS)
        let browser = await Self.browserWithRidgeLine()
        let coordinator = MapView.Coordinator()
        let view = mapView(community: browser)
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)
        await settle(until: "the shared hike's line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }
        map.setRegion(Self.ridgeRegion(), animated: false)

        #expect(
            coordinator.routeTapTarget(at: pointOnTheRidge(in: map), in: map)
                == .communityListing(.stub(id: "ridge"))
        )
        #endif
    }

    // MARK: - What the map's own controls keep

    /// A recognizer on the map sees a touch whatever the view under it does
    /// with it.
    @Test("a tap on a map control is not a tap on a line")
    func aTapOnAControlIsNotATapOnALine() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = mapShowingTheRidge(coordinator)
        defer { detach(map) }

        // Squarely on the line, which a hit-test can resolve and a distance
        // cannot.
        let button = try #require(coordinator.trackingButton)
        let onTheLine = pointOnTheRidge(in: map)
        #expect(
            coordinator.routeTapTarget(at: onTheLine, in: map) == .drawnRoute,
            "the line is where the button is about to be"
        )
        button.translatesAutoresizingMaskIntoConstraints = true
        button.frame = CGRect(
            x: onTheLine.x - Self.buttonRadius,
            y: onTheLine.y - Self.buttonRadius,
            width: Self.buttonRadius * 2,
            height: Self.buttonRadius * 2
        )

        #expect(coordinator.routeTapTarget(at: onTheLine, in: map) == nil)
        #endif
    }

    /// Nothing a tap on a tip's card lands on is a `UIControl`, because TipKit
    /// draws in SwiftUI.
    ///
    /// The card is a stand-in held where the map holds the real one, since a
    /// suite never reaches TipKit's store (``TipLaunch``). Its inner view is
    /// where TipKit draws, so the claim has to be found on the way up from it.
    @Test("a tap on a first-run tip's card is not a tap on a line")
    func aTapOnATipCardIsNotATapOnALine() {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = mapShowingTheRidge(coordinator)
        defer { detach(map) }
        let onTheLine = pointOnTheRidge(in: map)
        #expect(
            coordinator.routeTapTarget(at: onTheLine, in: map) == .drawnRoute,
            "the line is where the card is about to be"
        )

        let card = UIView(
            frame: CGRect(
                x: 0,
                y: onTheLine.y - Self.tipCardHeight / 2,
                width: map.bounds.width,
                height: Self.tipCardHeight
            )
        )
        card.addSubview(UIView(frame: card.bounds))
        map.addSubview(card)
        coordinator.tipCards.card = card

        #expect(coordinator.routeTapTarget(at: onTheLine, in: map) == nil)
        #endif
    }

    /// Half a minimum tap target, so that the button covers the point tapped.
    private static let buttonRadius: CGFloat = 22
    /// About a tip card's height with a two-line message.
    private static let tipCardHeight: CGFloat = 90

    private static func browserWithRidgeLine() async -> CommunityBrowser {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([
            .stub(id: "ridge", latitude: Ridge.latitude, longitude: Ridge.longitude),
        ])
        transport.outlinesResult = .success([
            "ridge": Fixture.ridgeRoute,
        ])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(ridgeRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        return browser
    }
}
