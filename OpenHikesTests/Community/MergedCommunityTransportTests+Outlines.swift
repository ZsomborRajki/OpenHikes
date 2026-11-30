//
//  MergedCommunityTransportTests+Outlines.swift
//  OpenHikesTests
//
//  The route outlines both halves answer in one dictionary, and what a
//  refusal on either side costs.
//
//  An extension of `MergedCommunityTransportTests` in a file of its own rather
//  than a suite of its own, for the reason `MergedCommunityTransportTests+Curated`
//  gives: the same type under test with the same two stubs behind it, split
//  off when the file it came from passed the length limit.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

// MARK: - Lines for both kinds, in one answer

extension MergedCommunityTransportTests {
    /// The map draws one array of lines, so the two kinds have to arrive in
    /// one dictionary keyed the same way. The second assertion is the load
    /// bearing one: CloudKit is asked about its own ids and *only* its own, so
    /// a page of mixed rows costs exactly one request and it carries nothing
    /// Overpass minted.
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

    /// A curated listing only exists because its line was already fetched, so
    /// drawing a page of them is a cache read rather than a request. A version
    /// that asked CloudKit for lines it could never hold would spend a public
    /// database round trip per pan for a dictionary that always came back
    /// empty.
    @Test("a page of curated routes costs no CloudKit request at all")
    func curatedOnlyOutlinesAskNothing() async throws {
        let trail = Self.trail(Relation.wimbach, named: "Wimbachweg", metersNorth: Offset.nearest)
        let merged = Self.merged(curated: [trail])
        let listing = CommunityListing(curated: trail, editedAt: .now)

        let outlines = try await merged.transport.outlines(for: [listing])

        #expect(merged.cloudKit.recording.outlineRequests.isEmpty)
        #expect(outlines[listing.id]?.count == trail.route.count)
    }

    /// The comment above used to say the curated half *needs no request at
    /// all*, and a loop of single lookups made that true only while every line
    /// happened to be cached. A long browse evicts entries and a saved link
    /// arrives with no search before it — and then a page of pins was one
    /// Overpass round trip each, at up to thirty seconds of server timeout
    /// apiece, from a path documented as a cache read.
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

    /// Partial by contract on both sides, which is what keeps one half's
    /// failure from clearing the other's lines off the map.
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

    /// The lookup throws only when it found nothing and Overpass refused, and
    /// answering that with an empty dictionary told the browser these pins
    /// have no line, so it never asked about them again until the next
    /// search. A refusal has to arrive as one, for the browser to free them.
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

    /// The mirror of the case above: a published line in hand is still drawn.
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

    /// A published hike shared before outlines were answers with no line, so a
    /// published half that succeeded can still leave nothing to draw, and then
    /// the curated refusal is the request's, or the browser would keep the
    /// refused pins as answered.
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

    /// Both halves failing leaves nothing to be partial about, so the request
    /// fails rather than answering an empty dictionary that reads as no lines.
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
