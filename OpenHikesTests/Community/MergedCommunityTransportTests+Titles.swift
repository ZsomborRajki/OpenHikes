//
//  MergedCommunityTransportTests+Titles.swift
//  OpenHikesTests
//
//  A name typed in the map's search field: neither half held for the other,
//  CloudKit's matches first on the page, and a square the routes' half could
//  not read said beside the rows.
//
//  An extension of `MergedCommunityTransportTests` for the reason the
//  `+PublishedFirst` file gives: the same type and the same two stubs, asked
//  by name rather than by area.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

extension MergedCommunityTransportTests {
    /// One title question, answered, with anything handed up early passed to
    /// `firstHalf`.
    private static func titleAnswer(
        _ merged: Merged,
        matching query: String = "wimbach",
        firstHalf: @escaping @Sendable ([CommunityListing]) async -> Void = { _ in /* not watched */ }
    ) async throws -> CommunityNearbyAnswer {
        try await merged.transport.listings(
            matching: query,
            near: Self.area,
            limit: Self.page,
            excluding: [],
            firstHalf: firstHalf
        )
    }

    private static var wimbachAndListing: Merged {
        merged(
            published: [Self.published("listing-a", metersNorth: Offset.near)],
            curated: [Self.trail(Relation.wimbach, named: "Wimbachgries", metersNorth: Offset.nearest)]
        )
    }

    @Test(
        "a typed name hands up CloudKit's matches while the routes' squares are still read",
        .timeLimit(.minutes(1))
    )
    func publishedTitleFirst() async throws {
        let merged = Self.wimbachAndListing
        let gate = AsyncGate()
        merged.overpass.beforeTitleReturn = { await gate.wait() }
        let early = Mutex<[[String]]>([])

        let answer = try await Self.titleAnswer(merged) { rows in
            early.withLock { $0.append(rows.map(\.id)) }
            await gate.open()
        }

        #expect(early.withLock { $0 } == [["listing-a"]], "once, with the published rows only")
        #expect(answer.listings.map(\.id) == ["listing-a", CommunityIdentity.curated(relationID: Relation.wimbach)])
    }

    /// Over a downloaded country with no signal, the routes are read off the
    /// device while CloudKit waits.
    @Test(
        "a typed name hands up the routes while CloudKit is still out, and CloudKit leads the page",
        .timeLimit(.minutes(1))
    )
    func curatedTitleFirst() async throws {
        let merged = Self.wimbachAndListing
        let gate = AsyncGate()
        merged.cloudKit.beforeListingsReturn = { await gate.wait() }
        let early = Mutex<[[String]]>([])

        let answer = try await Self.titleAnswer(merged) { rows in
            early.withLock { $0.append(rows.map(\.id)) }
            await gate.open()
        }

        let wimbach = CommunityIdentity.curated(relationID: Relation.wimbach)
        #expect(early.withLock { $0 } == [[wimbach]], "once, with the routes only")
        #expect(answer.listings.map(\.id) == ["listing-a", wimbach])
    }

    @Test("a typed name whose routes' half missed a square says so beside the rows")
    func titleMissedSquare() async throws {
        let missed = Self.wimbachAndListing
        missed.overpass.titleGap = .unavailable
        let whole = Self.wimbachAndListing

        let missedAnswer = try await Self.titleAnswer(missed)
        let wholeAnswer = try await Self.titleAnswer(whole)

        #expect(missedAnswer.curated == .partial(.unavailable))
        #expect(missedAnswer.listings.count == 2, "the rows that were read are still the answer")
        #expect(wholeAnswer.curated == .trails(1))
    }
}
