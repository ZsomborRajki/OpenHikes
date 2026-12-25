//
//  MapCoordinatorTests+CommunityPins.swift
//  OpenHikesTests
//
//  The shared hikes' markers on the map: they arrive with no SwiftUI in between,
//  and a tap on one opens the preview its row in the list opens.
//
//  The assertions name MapKit's own classes on purpose, as the photo pins' do. A
//  custom annotation view would look the same in a screenshot and lose the drop,
//  the selection growth and the decluttering.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

extension MapCoordinatorTests {
    private func loadedBrowser(
        _ listings: [CommunityListing]
    ) async -> (browser: CommunityBrowser, transport: StubCommunityTransport) {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success(listings)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        return (browser, transport)
    }

    @Test("a hiker who has not opted in gets no pins")
    func nothingIsDrawnBeforeOptingIn() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        #expect(coordinator.communityAnnotations.isEmpty)
        #expect(!map.annotations.contains { $0 is CommunityMapAnnotation })
    }

    @Test("published hikes become annotations on the map")
    func listingsBecomeAnnotations() async {
        let (browser, _) = await loadedBrowser([
            .stub(id: "ridge", latitude: 47.63, longitude: 12.86),
            .stub(id: "summit", latitude: 47.64, longitude: 12.89),
        ])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }

        await settle(until: "the shared hikes to reach the map") {
            coordinator.communityAnnotations.count == 2
        }
        #expect(coordinator.communityAnnotations.map(\.listing.id) == ["ridge", "summit"])
        #expect(map.annotations.compactMap { $0 as? CommunityMapAnnotation }.count == 2)
    }

    @Test("hiding the section takes the pins off the map")
    func hidingRemovesTheAnnotations() async {
        let (browser, _) = await loadedBrowser([.stub()])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the shared hike to reach the map") {
            !coordinator.communityAnnotations.isEmpty
        }

        browser.stopBrowsing()
        await settle(until: "the shared hike to leave the map") {
            coordinator.communityAnnotations.isEmpty
        }
        #expect(!map.annotations.contains { $0 is CommunityMapAnnotation })
    }

    /// A rebuild drops every marker again in front of the hiker, and closes a
    /// callout they had open.
    @Test("republishing the same listings leaves the annotations alone")
    func anUnchangedCommunityRepublishKeepsTheAnnotations() async throws {
        let listing = CommunityListing.stub()
        let (browser, _) = await loadedBrowser([listing])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the shared hike to reach the map") {
            !coordinator.communityAnnotations.isEmpty
        }
        let original = try #require(coordinator.communityAnnotations.first)

        coordinator.applyCommunityPins([listing], on: map)

        #expect(coordinator.communityAnnotations.first === original)
    }

    /// The merged answer lands over its own first half, which is what the hiker
    /// has been reading. A curated route comes back under another fetch date.
    @Test("a callout stays open while the rest of the answer lands, a route fetched again included")
    func anOpenSharedHikeStaysOpen() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        var route = CommunityListing.stub(id: "route")
        route.origin = .openStreetMap(relationID: 1, facts: CuratedTrailFacts())
        coordinator.applyCommunityPins([route], on: map)
        let open = try #require(coordinator.communityAnnotations.first)
        map.selectAnnotation(open, animated: false)

        route.publishedAt += 60
        coordinator.applyCommunityPins([.stub(id: "ridge", latitude: 47.64), route], on: map)

        #expect(coordinator.communityAnnotations.map(\.listing.id) == ["ridge", "route"])
        #expect(coordinator.communityAnnotations.last === open)
        #expect(open.listing == route, "a tap opens the newest answer")
        #expect(map.selectedAnnotations.contains { $0 === open })

        route.title = "Renamed"
        coordinator.applyCommunityPins([route], on: map)

        #expect(coordinator.communityAnnotations.map(\.title) == ["Renamed"])
        #expect(map.annotations.compactMap { $0 as? CommunityMapAnnotation }.map(\.title) == ["Renamed"])
    }

    @Test("a shared hike is a marker with a callout that opens it")
    func aCommunityPinUsesMapKitsMarkerAndCallout() async throws {
        #if os(iOS)
        let (browser, _) = await loadedBrowser([.stub()])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the shared hike to reach the map") {
            !coordinator.communityAnnotations.isEmpty
        }
        let annotation = try #require(coordinator.communityAnnotations.first)

        let view = try #require(
            coordinator.mapView(map, viewFor: annotation) as? MKMarkerAnnotationView
        )
        #expect(view.canShowCallout)
        #expect(view.glyphImage != nil)
        // One of a page of results rather than a place the hiker asked to be
        // shown, so MapKit may hide it behind a neighbour.
        #expect(view.displayPriority == .defaultHigh)
        #expect(view.rightCalloutAccessoryView != nil)
        #expect(view.accessibilityIdentifier == "community-hike-pin")
        #expect(view.accessibilityLabel?.isEmpty == false)
        #expect(annotation.title == "Pilis Ridge")
        #expect(annotation.subtitle?.isEmpty == false)
        #endif
    }

    /// The look is MapKit's own for a subtitle, which this line stands in for.
    @Test("a callout's second line is drawn as a subtitle and spoken with its unit in words")
    func theCalloutLineIsSpokenInWords() throws {
        #if os(iOS)
        let meters = 5200.0
        let pin = CommunityMapAnnotation(listing: .stub(distanceMeters: meters))

        let view = try #require(MapView.Coordinator().mapView(MKMapView(), viewFor: pin))
        let line = try #require(view.detailCalloutAccessoryView as? UILabel)

        #expect(line.text == "\(HikeFormat.length(meters)) · by Anna")
        #expect(line.accessibilityLabel == "\(HikeFormat.spokenLength(meters)), by Anna")
        #expect(line.font == .preferredFont(forTextStyle: .footnote))
        #expect(line.textColor == .secondaryLabel)
        #expect(line.numberOfLines == 1)
        #expect(line.adjustsFontForContentSizeCategory)
        #endif
    }

    /// MapKit hands a marker on from one hike to the next.
    @Test("a reused marker takes on the new hike’s distance and drops the previous author")
    func aReusedMarkerUpdatesTheCalloutLine() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = ReusingMapView()
        let spare = try #require(
            coordinator.mapView(map, viewFor: CommunityMapAnnotation(listing: .stub()))
        )
        #expect(spare.detailCalloutAccessoryView != nil, "precondition: the last hike had a line")
        map.spare = spare
        let listing = CommunityListing.stub(authorName: "", distanceMeters: 1000)
        let view = coordinator.mapView(map, viewFor: CommunityMapAnnotation(listing: listing))

        #expect(view === spare)
        let line = try #require(spare.detailCalloutAccessoryView as? UILabel)
        #expect(line.text == HikeFormat.length(listing.distanceMeters))
        #expect(line.accessibilityLabel == HikeFormat.spokenLength(listing.distanceMeters))
        #endif
    }

    /// One delegate callback serves every kind of annotation, and a shared hike
    /// could come out as the 18 pt scrub dot.
    @Test("the selection dot and a shared hike get different views")
    func theHighlightDotIsNotACommunityPin() async throws {
        let (browser, _) = await loadedBrowser([.stub()])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the shared hike to reach the map") {
            !coordinator.communityAnnotations.isEmpty
        }
        let pin = try #require(coordinator.communityAnnotations.first)

        let dot = MKPointAnnotation()
        dot.coordinate = CLLocationCoordinate2D(latitude: 47.64, longitude: 12.89)
        let dotView = try #require(coordinator.mapView(map, viewFor: dot))

        #expect(coordinator.mapView(map, viewFor: pin) is MKMarkerAnnotationView)
        #expect(!(dotView is MKMarkerAnnotationView))
        #expect(!dotView.canShowCallout)
    }

    /// The map cannot see the navigation stack, so what a tap opens is a closure
    /// the root view sets.
    @Test("tapping a pin's callout opens that hike")
    func tappingTheCalloutOpensTheListing() async throws {
        #if os(iOS)
        let (browser, _) = await loadedBrowser([.stub(id: "ridge")])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the shared hike to reach the map") {
            !coordinator.communityAnnotations.isEmpty
        }
        let annotation = try #require(coordinator.communityAnnotations.first)
        let view = try #require(
            coordinator.mapView(map, viewFor: annotation) as? MKMarkerAnnotationView
        )
        let accessory = try #require(view.rightCalloutAccessoryView as? UIControl)

        var opened: [String] = []
        browser.openListing = { opened.append($0.id) }
        coordinator.mapView(map, annotationView: view, calloutAccessoryControlTapped: accessory)

        #expect(opened == ["ridge"])
        #endif
    }
}

#if os(iOS)
/// Hands out ``spare``, because only MapKit can put a view in its own queue.
private final class ReusingMapView: MKMapView {
    var spare: MKAnnotationView?

    override func dequeueReusableAnnotationView(withIdentifier identifier: String) -> MKAnnotationView? {
        spare
    }
}
#endif
