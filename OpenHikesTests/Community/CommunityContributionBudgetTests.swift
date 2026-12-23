//
//  CommunityContributionBudgetTests.swift
//  OpenHikesTests
//
//  How much one tap on a community row may download. The query's limit bounds
//  how many sets come back and not the transfer, because one set may carry
//  ``CommunityPublisher/maximumPhotos`` pictures. So a budget is spent as well,
//  before the fetch, on the count in the published record
//  (``CommunitySchema/Contribution/photoCount``).
//
//  What fits is a **prefix**, oldest first. Skipping a set that is too large
//  would let a later one jump ahead of it, and what a gallery shows would
//  depend on what happened to fit.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Community contribution budget")
struct CommunityContributionBudgetTests {
    private static func record(
        _ id: String,
        photos: Int,
        authorID: String = "author-1"
    ) -> CloudKitCommunityTransport.ContributionRecord {
        CloudKitCommunityTransport.ContributionRecord(
            id: id,
            photoSubmissionID: "\(id)-submission",
            authorName: "Anna",
            authorID: authorID,
            publishedAt: Date(timeIntervalSince1970: 1_700_000_000),
            photoCount: photos
        )
    }

    private static func budget(
        _ counts: [Int]
    ) -> [CloudKitCommunityTransport.ContributionRecord] {
        CloudKitCommunityTransport.withinBudget(
            counts.enumerated().map { index, photos in
                record("c\(index)", photos: photos)
            }
        )
    }

    @Test("everything under the ceiling is kept")
    func aSmallHikeKeepsEverything() {
        #expect(Self.budget([3, 4, 2]).map(\.photoCount) == [3, 4, 2])
    }

    @Test("a set that would overflow stops the list")
    func theCeilingStops() {
        let ceiling = CloudKitCommunityTransport.maximumContributedPhotos
        #expect(Self.budget([ceiling, 1]).map(\.photoCount) == [ceiling])
        #expect(Self.budget([ceiling - 1, 1]).map(\.photoCount) == [ceiling - 1, 1])
        #expect(Self.budget([ceiling - 1, 2]).map(\.photoCount) == [ceiling - 1])
    }

    @Test("a later small set does not jump an earlier large one")
    func theOrderIsNotRearranged() {
        let ceiling = CloudKitCommunityTransport.maximumContributedPhotos
        let kept = Self.budget([4, ceiling, 1])

        #expect(kept.map(\.photoCount) == [4])
        #expect(!kept.contains { $0.photoCount == 1 })
    }

    /// Or a hike whose only set is over the budget would draw nothing. What one
    /// hiker may send bounds that case at source.
    @Test("a single oversized set is still drawn")
    func theFirstSetIsAlwaysTaken() {
        let overCap = CloudKitCommunityTransport.maximumContributedPhotos + 40
        #expect(Self.budget([overCap]).map(\.photoCount) == [overCap])
    }

    /// A record made by hand in the Console may have no count. It errs towards
    /// showing the photographs.
    @Test("a set with no recorded count costs nothing")
    func anUncountedSetSpendsNothing() {
        let ceiling = CloudKitCommunityTransport.maximumContributedPhotos
        #expect(Self.budget([0, 0, ceiling]).count == 3)
    }

    @Test("no contributions is no work")
    func nothingIsNothing() {
        #expect(Self.budget([]).isEmpty)
    }

    /// ``CommunitySchema/Contribution/authorID`` carries no index,
    /// deliberately, so a blocked contributor cannot be kept out of the
    /// predicate. The server counts their sets towards the limit, and without
    /// another page one of them would hide everybody else's photographs for
    /// good. `CommunityBudgetedQueryTests` holds the paging that spends this.
    @Test("a page of one blocked contributor's sets buys another page")
    func blockedSetsDoNotSpendTheQueryLimit() {
        let limit = CloudKitCommunityTransport.maximumContributions
        var budget = CommunityPageBudget<CloudKitCommunityTransport.ContributionRecord>(
            limit: limit,
            excluding: ["author-1"]
        )
        let blockedPage = (0..<limit).map { Self.record("blocked-\($0)", photos: 1) }

        let wantsMore = budget.accept(blockedPage, hasMore: true)
        #expect(wantsMore, "a page of nothing must ask again")
        #expect(budget.results.isEmpty)

        let ordinary = Self.record("c1", photos: 1, authorID: "author-2")
        _ = budget.accept([ordinary], hasMore: false)
        #expect(budget.results.map(\.id) == ["c1"])
    }

    @Test("with nobody blocked the first page is the answer")
    func nothingBlockedIsOneRequest() {
        var budget = CommunityPageBudget<CloudKitCommunityTransport.ContributionRecord>(
            limit: CloudKitCommunityTransport.maximumContributions,
            excluding: []
        )
        let page = (0..<CloudKitCommunityTransport.maximumContributions)
            .map { Self.record("c\($0)", photos: 1) }

        let wantsMore = budget.accept(page, hasMore: true)
        #expect(!wantsMore)
        #expect(budget.requestsMade == 1)
        #expect(budget.results.count == CloudKitCommunityTransport.maximumContributions)
    }

    /// The photo budget has to be reachable within the sets the query returns,
    /// or one of the two bounds nothing.
    @Test("the two ceilings are about different things and both bite")
    func bothCeilingsAreLoadBearing() {
        let sets = CloudKitCommunityTransport.maximumContributions
        let photos = CloudKitCommunityTransport.maximumContributedPhotos
        #expect(sets > 1, "a set limit of one would make the photo budget unreachable")
        #expect(
            photos < sets * CommunityPublisher.maximumPhotos,
            """
            the photo budget has to be the binding one at full sets — \
            \(photos) against \(sets) × \(CommunityPublisher.maximumPhotos)
            """
        )
    }
}
