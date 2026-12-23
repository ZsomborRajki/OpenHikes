//
//  CommunityPreviewPageTests.swift
//  OpenHikesTests
//
//  What `CommunityHikeView.prepare(_:)` works out for a shared hike's preview:
//  which distance the page states, and whether there is a chart to draw.
//
//  A profile with no samples is a route with no heights, and `nil` is a pass
//  over the route that was cancelled. The screen must not say the first about
//  the second.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Community preview page")
struct CommunityPreviewPageTests {
    /// As ``HikeDetailPreparation`` writes the Distance tile, so that what is
    /// compared is what a hiker reads.
    nonisolated private static func formatted(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    private static func detail(
        listing: CommunityListing = .stub(),
        route: [RouteCoordinate] = Fixture.ridgeRoute
    ) -> CommunityHikeDetail {
        CommunityHikeDetail(
            listing: listing,
            route: route,
            trackDescription: "A ridge walk",
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: 0
        )
    }

    private static func distanceStat(
        of page: HikeDetailPreparedContent
    ) -> String? {
        page.figures.headline.first { $0.label == "Distance" }?.value
    }

    /// The listing's distance is a number the submitting app wrote beside the
    /// route. Compared with the imported hike and not with the route's
    /// `lengthMeters`, because those are the two screens that have to agree.
    @Test("the page states the route's length, not the listing's")
    func statedDistanceMatchesTheImportedHike() async throws {
        let context = try Fixture.modelContext()
        let listing = CommunityListing.stub(distanceMeters: 999_999)
        let detail = Self.detail(listing: listing)

        let page = try #require(await CommunityHikeView.prepare(detail))
        let outcome = await CommunityImport.importHike(detail, into: context)
        let hike = try #require(outcome.hike)

        #expect(Self.distanceStat(of: page) == Self.formatted(hike.distanceMeters))
        #expect(Self.distanceStat(of: page) != Self.formatted(listing.distanceMeters))
    }

    /// One sample has nothing to interpolate between, and the screen draws it
    /// as no elevation data.
    @Test("a route with elevations gives the chart something to plot")
    func aRouteWithElevationsIsPlotted() async throws {
        let page = try #require(await CommunityHikeView.prepare(Self.detail()))

        #expect(page.profile.samples.count > 1)
        #expect(page.profile.elevationRange != nil)
    }

    @Test("a route without elevations prepares, and plots nothing")
    func aRouteWithoutElevationsIsAnAnswer() async throws {
        let flat = Fixture.ridgeRoute.map { point in
            RouteCoordinate(
                latitude: point.latitude,
                longitude: point.longitude,
                timestamp: point.timestamp
            )
        }

        let page = try #require(
            await CommunityHikeView.prepare(Self.detail(route: flat))
        )

        #expect(page.profile.samples.isEmpty)
        #expect(Self.distanceStat(of: page) != nil)
    }
}
