//
//  MergedCommunityTransportTests+Outlines.swift
//  OpenHikesTests
//
//  The route outlines both halves answer in one dictionary, and what a refusal
//  on either side costs.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

// MARK: - Lines for both kinds, in one answer

extension MergedCommunityTransportTests {
    /// CloudKit is asked once, and about its own ids alone.
    @Test("one dictionary answers for both kinds, and CloudKit sees only its own ids")
    func outlinesAnswerForBothKinds() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.near)
        let publishedListing = Self.published("listing-a", metersNorth: Offset.nearest)
        let curatedListing = CommunityListing(curated: trail, editedAt: .now)
        let merged = Self.merged(published: [publishedListing], curated: [trail])
        merged.cloudKit.outlinesResult = .success([
            "listing-a": [
                RouteCoordinate(latitude: Self.center.latitude, longitude: Self.center.longitude),
                RouteCoordinate(latitude: Self.center.latitude, longitude: Self.center.longitude),
            ],
        ])

        let outlines = try await merged.transport.outlines(for: [publishedListing, curatedListing])

        #expect(Set(outlines.keys) == ["listing-a", curatedListing.id])
        #expect(merged.cloudKit.recording.outlineRequests == [["listing-a"]])
        #expect(outlines[curatedListing.id]?.count == trail.route.count)
    }

    /// CloudKit holds no line for one, so asking would spend a round trip on an
    /// empty answer.
    @Test("a page of curated routes costs no CloudKit request at all")
    func curatedOnlyOutlinesAskNothing() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest)
        let merged = Self.merged(curated: [trail])
        let listing = CommunityListing(curated: trail, editedAt: .now)

        let outlines = try await merged.transport.outlines(for: [listing])

        #expect(merged.cloudKit.recording.outlineRequests.isEmpty)
        #expect(outlines[listing.id]?.count == trail.route.count)
    }

    /// A lookup for each pin would be an Overpass round trip for every line the
    /// cache does not hold.
    @Test("a page of curated pins is one question, not one per pin")
    func curatedOutlinesAreAskedInOneGo() async throws {
        let trails = (0..<Self.page).map { index in
            Self.trail(Relation.base + Int64(index), named: "Weg \(index)", metersNorth: Offset.near)
        }
        let merged = Self.merged(curated: trails)
        let listings = trails.map { CommunityListing(curated: $0, editedAt: .now) }

        let outlines = try await merged.transport.outlines(for: listings)

        #expect(outlines.count == Self.page)
        #expect(
            merged.overpass.recording.trailRequests == trails.map(\.relationID),
            "every relation, asked once, in one call"
        )
    }

    @Test("CloudKit failing costs its own lines and not the curated ones")
    func aFailedPublishedOutlineLeavesTheCuratedLines() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.near)
        let publishedListing = Self.published("listing-a", metersNorth: Offset.nearest)
        let curatedListing = CommunityListing(curated: trail, editedAt: .now)
        let merged = Self.merged(published: [publishedListing], curated: [trail])
        merged.cloudKit.outlinesResult = .failure(.unreachable)

        let outlines = try await merged.transport.outlines(for: [publishedListing, curatedListing])

        #expect(outlines["listing-a"] == nil)
        #expect(outlines[curatedListing.id]?.count == trail.route.count)
    }

    /// An empty dictionary would tell the browser that these pins have no line,
    /// and it would not ask about them again until the next search.
    @Test("a refused curated lookup is the failure of a curated-only request")
    func aRefusedCuratedLookupFailsACuratedOnlyRequest() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest)
        let merged = Self.merged(curated: [trail])
        merged.overpass.lookupError = TrailGraphProviderError.rateLimited(retryAfter: 60)
        let listing = CommunityListing(curated: trail, editedAt: .now)

        await #expect(throws: TrailGraphProviderError.rateLimited(retryAfter: 60)) {
            try await merged.transport.outlines(for: [listing])
        }
    }

    @Test("a refused curated lookup costs its own lines and not the published ones")
    func aRefusedCuratedLookupLeavesThePublishedLines() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.near)
        let publishedListing = Self.published("listing-a", metersNorth: Offset.nearest)
        let curatedListing = CommunityListing(curated: trail, editedAt: .now)
        let merged = Self.merged(published: [publishedListing], curated: [trail])
        merged.overpass.lookupError = TrailGraphProviderError.rateLimited(retryAfter: 60)
        merged.cloudKit.outlinesResult = .success([
            "listing-a": [
                RouteCoordinate(latitude: Self.center.latitude, longitude: Self.center.longitude),
                RouteCoordinate(latitude: Self.center.latitude, longitude: Self.center.longitude),
            ],
        ])

        let outlines = try await merged.transport.outlines(for: [publishedListing, curatedListing])

        #expect(Set(outlines.keys) == ["listing-a"])
    }

    /// A hike published before outlines existed has no line, so the published
    /// half can succeed and still leave nothing to draw.
    @Test("a refused curated lookup fails a request whose published half drew nothing")
    func aRefusedCuratedLookupFailsWhenThePublishedHalfDrewNothing() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.near)
        let publishedListing = Self.published("listing-a", metersNorth: Offset.nearest)
        let curatedListing = CommunityListing(curated: trail, editedAt: .now)
        let merged = Self.merged(published: [publishedListing], curated: [trail])
        merged.overpass.lookupError = TrailGraphProviderError.rateLimited(retryAfter: 60)
        merged.cloudKit.outlinesResult = .success([:])

        await #expect(throws: TrailGraphProviderError.rateLimited(retryAfter: 60)) {
            try await merged.transport.outlines(for: [publishedListing, curatedListing])
        }
    }

    @Test("both halves failing fails the request")
    func bothHalvesFailingFailsTheRequest() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.near)
        let publishedListing = Self.published("listing-a", metersNorth: Offset.nearest)
        let curatedListing = CommunityListing(curated: trail, editedAt: .now)
        let merged = Self.merged(published: [publishedListing], curated: [trail])
        merged.overpass.lookupError = TrailGraphProviderError.rateLimited(retryAfter: 60)
        merged.cloudKit.outlinesResult = .failure(.unreachable)

        await #expect(throws: (any Error).self) {
            try await merged.transport.outlines(for: [publishedListing, curatedListing])
        }
    }
}
