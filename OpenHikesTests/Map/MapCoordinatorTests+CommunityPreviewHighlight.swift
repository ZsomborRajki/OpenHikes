//
//  MapCoordinatorTests+CommunityPreviewHighlight.swift
//  OpenHikesTests
//
//  The dot that an open preview's chart position puts on the shared hike's line:
//  what MapKit is given for one. When there is one is
//  `CommunityMapPreviewHighlightTests`'.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftUI
import Testing

extension MapCoordinatorTests {
    private enum PreviewDot {
        static let latitude: Double = 47.62
        static let longitude: Double = 12.86
        /// How far north each point of the route is from the last.
        static let step: Double = 0.01
        static let route = (0..<3).map { index in
            RouteCoordinate(latitude: latitude + Double(index) * step, longitude: longitude)
        }
        /// Half way along the route's first stretch, and half way along its
        /// second.
        static let partWay = CLLocationCoordinate2D(latitude: latitude + step / 2, longitude: longitude)
        static let further = CLLocationCoordinate2D(latitude: latitude + step + step / 2, longitude: longitude)
        static let tolerance = 1e-9
    }

    private func previewing(_ listing: CommunityListing) -> CommunityBrowser {
        let browser = CommunityBrowser(transport: nil, blockList: .scratch())
        browser.preview.opened(listing)
        browser.preview.loaded(PreviewDot.route, of: listing)
        return browser
    }

    @Test("scrubbing a preview's chart puts a dot on its line")
    func aPreviewScrubPutsADotOnTheMap() async throws {
        let listing = CommunityListing.stub(id: "ridge")
        let browser = previewing(listing)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }

        browser.preview.scrubbed(to: PreviewDot.partWay, of: listing)
        await settle(until: "the preview's dot to reach the map") {
            coordinator.communityPreviewHighlight != nil
        }

        let dot = try #require(coordinator.communityPreviewHighlight)
        #expect(map.annotations.contains { $0 === dot })
        #expect(dot.coordinate.latitude.isApproximatelyEqual(
            to: PreviewDot.partWay.latitude,
            absoluteTolerance: PreviewDot.tolerance
        ))
        #expect(
            coordinator.highlightAnnotation == nil,
            "the hiker's own dot belongs to their selected route, not to this one"
        )
    }

    /// A drag reports at display rate, and a new annotation for each sample would
    /// churn MapKit's views.
    @Test("scrubbing a preview's chart moves one dot rather than replacing it")
    func aPreviewScrubMovesTheDotInPlace() async throws {
        let listing = CommunityListing.stub(id: "ridge")
        let browser = previewing(listing)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        browser.preview.scrubbed(to: PreviewDot.partWay, of: listing)
        await settle(until: "the preview's dot to reach the map") {
            coordinator.communityPreviewHighlight != nil
        }
        let dot = try #require(coordinator.communityPreviewHighlight)

        browser.preview.scrubbed(to: PreviewDot.further, of: listing)
        await settle(until: "the dot to follow the chart") {
            dot.coordinate.latitude.isApproximatelyEqual(
                to: PreviewDot.further.latitude,
                absoluteTolerance: PreviewDot.tolerance
            )
        }

        #expect(coordinator.communityPreviewHighlight === dot, "the same dot, moved")
        #expect(map.annotations.filter { $0 is CommunityPreviewHighlightAnnotation }.count == 1)
    }

    /// The route tint is the hiker's selected hike's, and red here so the two
    /// cannot be mistaken for each other. In front of every pin, because the dot
    /// starts at the trailhead, where the hike's own marker stands, and the
    /// default z-order leaves MapKit free to draw it underneath.
    @Test("a preview's dot is drawn in its line's colour, in front of the pins")
    func aPreviewDotWearsTheListingsColor() async throws {
        let listing = CommunityListing.stub(id: "ridge")
        let browser = previewing(listing)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        coordinator.drawnStyle.tint = .red

        browser.preview.scrubbed(to: PreviewDot.partWay, of: listing)
        await settle(until: "the preview's dot to reach the map") {
            coordinator.communityPreviewHighlight != nil
        }
        let dot = try #require(coordinator.communityPreviewHighlight)

        let view = try #require(coordinator.mapView(map, viewFor: dot))
        #expect(view.canShowCallout == false)
        #expect(view.zPriority == .max)
        #if canImport(UIKit)
        #expect(view.layer.backgroundColor == UIColor(listing.tint).withAlphaComponent(1).cgColor)
        #expect(view.layer.backgroundColor != UIColor(Color.red).withAlphaComponent(1).cgColor)
        #endif
    }

    @Test("closing the preview takes its dot off the map")
    func closingThePreviewRemovesItsDot() async {
        let listing = CommunityListing.stub(id: "ridge")
        let browser = previewing(listing)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        browser.preview.scrubbed(to: PreviewDot.partWay, of: listing)
        await settle(until: "the preview's dot to reach the map") {
            coordinator.communityPreviewHighlight != nil
        }

        browser.preview.closed(listing)
        await settle(until: "the dot to leave with its preview") {
            coordinator.communityPreviewHighlight == nil
        }

        #expect(!map.annotations.contains { $0 is CommunityPreviewHighlightAnnotation })
    }

    /// Observation coalesces what lands between two hops, so the dot can go from
    /// one hike to the next in one pass. Moved, it would carry the first hike's
    /// color onto the second one's line.
    @Test("a dot for another hike replaces the last one rather than moving it")
    func aDotForAnotherHikeIsANewDot() throws {
        let first = CommunityListing.stub(id: "ridge")
        let second = CommunityListing.stub(id: "summit", submissionID: "submission-2")
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        coordinator.applyCommunityPreviewHighlight((first, PreviewDot.partWay), on: map)
        let firstDot = try #require(coordinator.communityPreviewHighlight)
        coordinator.applyCommunityPreviewHighlight((second, PreviewDot.further), on: map)
        let secondDot = try #require(coordinator.communityPreviewHighlight)

        #expect(secondDot !== firstDot)
        #expect(secondDot.listingID == "summit")
        #expect(secondDot.tint == second.tint)
        #expect(!map.annotations.contains { $0 === firstDot })
        #expect(map.annotations.filter { $0 is CommunityPreviewHighlightAnnotation }.count == 1)
    }

    #if canImport(UIKit)
    /// MapKit recycles the dot's view at whatever alpha the last dot was faded to.
    /// The move that fades a dot runs before MapKit has made its view, so the
    /// fade has to be decided where the view is handed out.
    @Test("a recycled dot view is not left at the last dot's fade")
    func aRecycledDotViewIsNotLeftFaded() throws {
        let listing = CommunityListing.stub(id: "ridge")
        let coordinator = MapView.Coordinator()
        let map = RecyclingMapView()
        let recycled = MKAnnotationView(
            annotation: nil,
            reuseIdentifier: CommunityPreviewHighlightAnnotation.reuseIdentifier
        )
        recycled.alpha = MapView.Coordinator.overlapFadedAlpha
        map.recycled = recycled
        let dot = CommunityPreviewHighlightAnnotation(listing: listing, coordinate: PreviewDot.partWay)

        let view = try #require(coordinator.mapView(map, viewFor: dot))

        #expect(view === recycled, "precondition: the dot was handed the faded view")
        #expect(view.alpha == 1, "no location puck on this map, so nothing to fade against")
    }
    #endif
}

#if canImport(UIKit)
/// A map whose reuse queue holds one view, which is how a test gets MapKit's
/// recycling without putting a map on screen.
private final class RecyclingMapView: MKMapView {
    var recycled: MKAnnotationView?

    override func dequeueReusableAnnotationView(withIdentifier identifier: String) -> MKAnnotationView? {
        guard recycled?.reuseIdentifier == identifier else { return nil }
        defer { recycled = nil }
        return recycled
    }
}
#endif
