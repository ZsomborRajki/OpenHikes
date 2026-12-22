//
//  CommunityQueryPolicyTests.swift
//  OpenHikesTests
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

/// What a search of the map on screen asks about: when it is too far out to ask
/// at all, how small a question gets, and how long a page it asks for.
@Suite("Community query policy")
struct CommunityQueryPolicyTests {
    /// A region whose longer edge is `spanMeters` across.
    private static func region(
        latitude: Double = 47.63,
        longitude: Double = 12.86,
        spanMeters: Double = 20_000
    ) -> MKCoordinateRegion {
        let degrees = spanMeters / 111_320
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            span: MKCoordinateSpan(latitudeDelta: degrees, longitudeDelta: degrees)
        )
    }

    /// The band that used to sit between two ceilings, asserted from the
    /// inside. A radius past the curated one was asked about, spent a CloudKit
    /// query, and came back with no curated trails and nothing on screen
    /// saying why.
    @Test("a radius past the curated ceiling is too far out")
    func theCuratedCeilingIsThePolicysCeiling() {
        let ceiling = CuratedTrailQuery.maximumRadiusMeters * 2

        #expect(CommunityQueryPolicy.searchArea(for: Self.region(spanMeters: ceiling + 1)) == nil)
        #expect(
            CommunityQueryPolicy.searchArea(for: Self.region(spanMeters: ceiling)) != nil,
            "the ceiling itself is still a question worth asking"
        )
    }

    @Test("zoomed out over a continent, there is nothing to ask")
    func continentalZoomIsRefused() {
        #expect(CommunityQueryPolicy.searchArea(for: Self.region(spanMeters: 2_000_000)) == nil)
    }

    // MARK: - How long a page is

    /// Twice the page past the width Overpass is asked about, where the
    /// OpenStreetMap rows come out of the squares with their lines. The line
    /// itself belongs to the ordinary page: Overpass may still be what
    /// answers there, and its page is no longer.
    @Test("a search wider than Overpass is asked about asks for a longer page")
    func aWideSearchAsksForALongerPage() throws {
        let line = CuratedTrailQuery.maximumOverpassRadiusMeters * 2
        let valley = try #require(CommunityQueryPolicy.searchArea(for: Self.region()))
        let atTheLine = try #require(CommunityQueryPolicy.searchArea(for: Self.region(spanMeters: line * 0.999)))
        let wide = try #require(CommunityQueryPolicy.searchArea(for: Self.region(spanMeters: line * 1.01)))
        let widest = try #require(
            CommunityQueryPolicy.searchArea(for: Self.region(spanMeters: CuratedTrailQuery.maximumRadiusMeters * 2))
        )

        #expect(CommunityQueryPolicy.resultLimit(for: valley) == CommunityQueryPolicy.resultLimit)
        #expect(CommunityQueryPolicy.resultLimit(for: atTheLine) == CommunityQueryPolicy.resultLimit)
        #expect(CommunityQueryPolicy.resultLimit(for: wide) == CommunityQueryPolicy.wideResultLimit)
        #expect(CommunityQueryPolicy.resultLimit(for: widest) == CommunityQueryPolicy.wideResultLimit)
        #expect(CommunityQueryPolicy.wideResultLimit > CommunityQueryPolicy.resultLimit)
    }

    /// A zoomed-right-in map still asks about a usable area rather than the
    /// hundred metres on screen, because the server cannot answer finer.
    @Test("the radius never drops below what the server can resolve")
    func radiusHasAFloor() throws {
        let area = try #require(CommunityQueryPolicy.searchArea(for: Self.region(spanMeters: 200)))
        #expect(area.radiusMeters == CommunityQueryPolicy.minimumRadiusMeters)
    }
}
