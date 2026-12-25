//
//  MapCoordinatorTests+LocationAccess.swift
//  OpenHikesTests
//
//  Which of the two buttons the tracking capsule is showing.
//
//  `MKUserTrackingButton` sends its tap to the map view, and a map asked to
//  follow a user it may not locate spins a small indicator and gives up. The
//  glyph is private and the tap never reaches the app, so the only way to stop
//  that is to show another button.
//
//  The suite's own `locationManager` has whatever status the test host was
//  granted, so these build one around a stub.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import Testing
#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
extension MapCoordinatorTests {
    /// A feed whose authorization the test sets, and which does nothing else.
    private final class StubAccessSource: ForegroundLocationSource {
        var foregroundAuthorizationStatus: CLAuthorizationStatus
        weak var delegateObject: AnyObject?
        var desiredAccuracy: CLLocationAccuracy = kCLLocationAccuracyBest
        var distanceFilter: CLLocationDistance = kCLDistanceFilterNone

        init(_ status: CLAuthorizationStatus) {
            foregroundAuthorizationStatus = status
        }

        var foregroundDelegate: CLLocationManagerDelegate? {
            get { delegateObject as? CLLocationManagerDelegate }
            set { delegateObject = newValue }
        }

        func requestWhenInUseAuthorization() { /* nothing to answer here */ }
        func startUpdatingLocation() { /* no fixes in these tests */ }
        func stopUpdatingLocation() { /* nor any to end */ }
    }

    private func makeMapForAccess(
        _ status: CLAuthorizationStatus
    ) -> (MKMapView, MapView.Coordinator, LocationManager) {
        let manager = LocationManager(manager: StubAccessSource(status))
        let coordinator = MapView.Coordinator()
        let view = mapView(locationManager: manager)
        return (makeMap(view, coordinator), coordinator, manager)
    }

    @Test("an authorized map shows MapKit's own button")
    func authorizedShowsTrackingButton() {
        let (map, coordinator, _) = makeMapForAccess(.authorizedWhenInUse)
        defer { detach(map) }

        #expect(coordinator.trackingGlyph?.isHidden == false)
        #expect(coordinator.refusedTrackingButton?.isHidden == true)
    }

    /// The reported one. The button that spins is gone before it can be
    /// tapped — this is drawn on the map's first pass, because a hiker who
    /// refused months ago has no authorization change coming to prompt a
    /// second.
    @Test("a refused map shows the stand-in instead")
    func deniedShowsRefusedButton() {
        let (map, coordinator, _) = makeMapForAccess(.denied)
        defer { detach(map) }

        #expect(coordinator.trackingGlyph?.isHidden == true)
        #expect(coordinator.refusedTrackingButton?.isHidden == false)
    }

    /// An unanswered prompt is not a refusal: the hiker has not said no, and
    /// MapKit's button is what asks.
    @Test("an unasked map shows MapKit's own button")
    func notDeterminedShowsTrackingButton() {
        let (map, coordinator, _) = makeMapForAccess(.notDetermined)
        defer { detach(map) }

        #expect(coordinator.trackingGlyph?.isHidden == false)
        #expect(coordinator.refusedTrackingButton?.isHidden == true)
    }

    /// The swap runs the other way too, which is what a trip to Settings and
    /// back looks like from here — and why this is observed rather than read
    /// once when the map is built.
    @Test("granting access later puts MapKit's button back")
    func grantingAccessRestoresTrackingButton() async {
        let source = StubAccessSource(.denied)
        let manager = LocationManager(manager: source)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(locationManager: manager), coordinator)
        defer { detach(map) }
        #expect(coordinator.refusedTrackingButton?.isHidden == false, "precondition: refused")

        source.foregroundAuthorizationStatus = .authorizedWhenInUse
        // What `sceneDidBecomeActive` does on the way back in: re-read the
        // grant, which is the assignment the observation below is waiting on.
        manager.resume()
        await settleDelegateHop(until: "the capsule to swap back") {
            coordinator.refusedTrackingButton?.isHidden == true
        }

        #expect(coordinator.trackingGlyph?.isHidden == false)
        #expect(coordinator.refusedTrackingButton?.isHidden == true)
    }

    /// …and a grant withdrawn in Settings takes it away again.
    @Test("withdrawing access swaps the stand-in back in")
    func withdrawingAccessShowsRefusedButton() async {
        let source = StubAccessSource(.authorizedWhenInUse)
        let manager = LocationManager(manager: source)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(locationManager: manager), coordinator)
        defer { detach(map) }
        #expect(coordinator.trackingGlyph?.isHidden == false, "precondition: authorized")

        source.foregroundAuthorizationStatus = .denied
        manager.resume()
        await settleDelegateHop(until: "the capsule to swap") {
            coordinator.refusedTrackingButton?.isHidden == false
        }

        #expect(coordinator.trackingGlyph?.isHidden == true)
    }

    // MARK: What the stand-in does when it is tapped

    @Test("tapping the stand-in raises the alert")
    func refusedButtonRaisesThePrompt() throws {
        let (map, coordinator, _) = makeMapForAccess(.denied)
        defer { detach(map) }
        let refused = try #require(coordinator.refusedTrackingButton)
        #expect(!mapControls.showsLocationAccess, "precondition: nothing showing")

        refused.sendActions(for: .touchUpInside)

        #expect(mapControls.showsLocationAccess)
    }

    /// A glyph is not a label, and this button replaces one MapKit had named.
    @Test("the stand-in carries a spoken name of its own")
    func refusedButtonIsNamed() throws {
        let (map, coordinator, _) = makeMapForAccess(.denied)
        defer { detach(map) }

        let refused = try #require(coordinator.refusedTrackingButton)
        #expect(refused.accessibilityLabel?.isEmpty == false)
        #expect(refused.accessibilityHint?.isEmpty == false)
        #expect(refused.accessibilityIdentifier == "location-access-refused")
        #expect(refused.configuration?.baseForegroundColor == .secondaryLabel)
    }
}
#endif
