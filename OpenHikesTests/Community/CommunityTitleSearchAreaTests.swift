//
//  CommunityTitleSearchAreaTests.swift
//  OpenHikesTests
//
//  Where a name typed in the map's search field is looked for among
//  OpenStreetMap's routes: around wherever the map last came to rest, whether
//  or not the *Community* tab is up, at least as far as the hills round a city
//  and no further than a pause in the typing can afford.
//
//  The rule is ``CommunityQueryPolicy/titleSearchArea(for:)``; the hand-over is
//  ``CommunityTitleSearch/search(matching:)``. What the transport does with the
//  area is `MergedCommunityTransportTests` and `CuratedTrailSourceTests+Names`.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@MainActor
@Suite("Community title search area", .timeLimit(.minutes(1)))
struct CommunityTitleSearchAreaTests {
    /// A map over Budapest `metersAcross` wide and as tall.
    private static func region(metersAcross: Double) -> MKCoordinateRegion {
        let center = CLLocationCoordinate2D(latitude: 47.497, longitude: 19.04)
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(
                latitudeDelta: metersAcross / RouteGeometry.metersPerDegreeLatitude,
                longitudeDelta: metersAcross / RouteGeometry.metersPerDegreeLongitude(atLatitude: center.latitude)
            )
        )
    }

    // MARK: - The rule

    /// A street's zoom: the trail starts twelve kilometres out, off the map.
    @Test("a name is looked for at least the lower bound around the middle of the map")
    func theFloor() {
        let region = Self.region(metersAcross: 2000)

        let area = CommunityQueryPolicy.titleSearchArea(for: region)

        #expect(area.radiusMeters == CommunityQueryPolicy.titleSearchRadiusMeters.lowerBound)
        #expect(area.latitude == region.center.latitude)
        #expect(area.longitude == region.center.longitude)
        #expect(area.visibleSpan == nil, "a circle around the map, not the part of it above the sheet")
    }

    @Test("between the bounds, a name is looked for as far as the map reaches")
    func asFarAsTheMap() {
        let region = Self.region(metersAcross: 70_000)

        let area = CommunityQueryPolicy.titleSearchArea(for: region)

        #expect(area.radiusMeters.isApproximatelyEqual(to: 35_000, absoluteTolerance: 1))
    }

    /// A map zoomed out to a country is looked in around its middle rather
    /// than not at all.
    @Test("a name is looked for no further than the upper bound")
    func theCeiling() {
        let area = CommunityQueryPolicy.titleSearchArea(for: Self.region(metersAcross: 600_000))

        #expect(area.radiusMeters == CommunityQueryPolicy.titleSearchRadiusMeters.upperBound)
    }

    // MARK: - The hand-over

    /// The request this feature was asked for: a trail typed in the field
    /// with the hiker on their own hikes, not browsing the community.
    @Test("a typed name carries the area where the map came to rest, with the Community tab away")
    func carriedWithoutBrowsing() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        let region = Self.region(metersAcross: 10_000)
        browser.regionDidSettle(region)

        browser.titleSearch.search(matching: "Sisakvirág tanösvény")
        await settleRequests(of: browser)

        #expect(!browser.isBrowsing)
        #expect(transport.recording.titleQueries == ["Sisakvirág tanösvény"])
        #expect(transport.recording.titleAreas == [CommunityQueryPolicy.titleSearchArea(for: region)])
        #expect(transport.recording.nearbyRequests.isEmpty, "a name asks nothing about the area's own hikes")
    }

    @Test("the area is where the map is when the name is asked for, not where it first came to rest")
    func theLatestRegion() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region(metersAcross: 10_000))
        let panned = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47.75, longitude: 18.9),
            span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)
        )
        browser.regionDidSettle(panned)

        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        #expect(transport.recording.titleAreas == [CommunityQueryPolicy.titleSearchArea(for: panned)])
    }

    /// The review's reproduction: a trail found, the sheet lowered, the map
    /// panned to the next valley and Return pressed on the same text.
    @Test("the same words over a map that has moved are asked again, and over the same map are not")
    func sameWordsMovedMap() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        let first = Self.region(metersAcross: 10_000)
        let panned = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47.75, longitude: 18.9),
            span: first.span
        )
        browser.regionDidSettle(first)
        browser.titleSearch.search(matching: "Ridge Loop")
        await settleRequests(of: browser)

        browser.titleSearch.search(matching: "Ridge Loop")
        await settleRequests(of: browser)
        browser.regionDidSettle(panned)
        browser.titleSearch.search(matching: "ridge loop ")
        await settleRequests(of: browser)

        #expect(transport.recording.titleQueries == ["Ridge Loop", "ridge loop"])
        #expect(
            transport.recording.titleAreas == [first, panned].map(CommunityQueryPolicy.titleSearchArea(for:))
        )
    }

    /// Cancelling a search does not stop it, so without the wait two would be
    /// out at once. The area is asked about last, by the same steps, so a second
    /// search that had not waited would have reached the transport before it.
    @Test("the same words over a map that has moved wait for the search they supersede")
    func movedMapWaitsForTheSearchItSupersedes() async {
        let transport = StubCommunityTransport()
        let gate = TestGate()
        transport.titleFirstHalf = (rows: [.stub(id: "early")], gate: gate)
        transport.listingsResult = .success([.stub(id: "whole")])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        let first = Self.region(metersAcross: 10_000)
        let panned = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47.75, longitude: 18.9),
            span: first.span
        )
        browser.regionDidSettle(first)
        browser.titleSearch.search(matching: "Ridge Loop")
        await settleDelegateHop(until: "the first search is out") {
            browser.titleSearch.matchingListings.map(\.id) == ["early"] && gate.isHolding
        }

        browser.regionDidSettle(panned)
        browser.titleSearch.search(matching: "Ridge Loop")
        browser.startBrowsing()
        await settleDelegateHop(until: "the area is asked about") {
            transport.recording.nearbyRequests.count == 1
        }
        #expect(transport.recording.titleQueries.count == 1, "the first search has not come back")

        gate.open()
        await settleRequests(of: browser)
        #expect(
            transport.recording.titleAreas == [first, panned].map(CommunityQueryPolicy.titleSearchArea(for:))
        )
        #expect(transport.recording.titleOverlap.most == 1)
        #expect(browser.titleSearch.matchingListings.map(\.id) == ["whole"])
    }

    /// The review's other reproduction: the square with the only match
    /// failed, CloudKit had nothing, and the same text could not ask again.
    @Test("an answer that missed a square lets the same words be asked again")
    func missedSquareAsksAgain() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([])
        transport.titleNotice = .incomplete(.unavailable)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region(metersAcross: 10_000))
        browser.titleSearch.search(matching: "Sisakvirág")
        await settleRequests(of: browser)

        transport.titleNotice = nil
        transport.listingsResult = .success([.stub(id: "found")])
        browser.titleSearch.search(matching: "Sisakvirág")
        await settleRequests(of: browser)
        browser.titleSearch.search(matching: "Sisakvirág")
        await settleRequests(of: browser)

        #expect(transport.recording.titleQueries == ["Sisakvirág", "Sisakvirág"], "and once whole, not a third time")
        #expect(browser.titleSearch.matchingListings.map(\.id) == ["found"])
    }

    @Test("a typed name's first half is drawn while the other half is still out")
    func titleFirstHalf() async {
        let transport = StubCommunityTransport()
        let gate = TestGate()
        transport.titleFirstHalf = (rows: [.stub(id: "early")], gate: gate)
        transport.listingsResult = .success([.stub(id: "whole")])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region(metersAcross: 10_000))

        browser.titleSearch.search(matching: "Sisakvirág")
        await settleDelegateHop(until: "the first half is drawn") {
            browser.titleSearch.matchingListings.map(\.id) == ["early"] && gate.isHolding
        }
        gate.open()
        await settleRequests(of: browser)

        #expect(browser.titleSearch.matchingListings.map(\.id) == ["whole"])
    }

    @Test("before the map has come to rest, a typed name carries no area")
    func noRegionYet() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())

        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        #expect(transport.recording.titleAreas == [nil])
    }
}
