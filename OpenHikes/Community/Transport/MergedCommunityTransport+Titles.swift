//
//  MergedCommunityTransport+Titles.swift
//  OpenHikes
//
//  A name typed in the map's search field, asked of both sources: CloudKit's
//  published hikes by title, and OpenStreetMap's routes by name around the
//  map. Split from `MergedCommunityTransport.swift` for length; the file
//  header there holds for this too, its fourth rule above all: neither half
//  is held for the other.
//

import Foundation
import OpenHikesData

nonisolated extension MergedCommunityTransport {
    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>
    ) async throws -> [CommunityListing] {
        try await listings(
            matching: query,
            near: area,
            limit: limit,
            excluding: excluding,
            firstHalf: { _ in /* the caller waits for the whole answer */ }
        ).listings
    }

    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        // Both halves at once, with whichever lands first handed up while the
        // other is still out — see the file header's fourth rule, which the
        // search field keeps as *Search this area* does. Every route goes up,
        // lineless or not: a match is a row in the search results, and the map
        // draws none of them until one is opened.
        let (publishedAnswer, curatedAnswer) = await race(
            published: {
                await attempt {
                    try await published.listings(matching: query, near: area, limit: limit, excluding: excluding)
                }
            },
            curated: {
                // This half cannot fail, only miss a square, so there is never
                // an outage to carry.
                let listing = await curated.trails(matching: query, near: area, limit: limit)
                return CuratedAttempt(trails: listing.trails, outage: nil, gap: listing.gap)
            },
            early: { trails in
                trails.prefix(max(0, limit)).map { CommunityListing(curated: $0, editedAt: .now) }
            },
            firstHalf: firstHalf
        )
        let (rows, failure) = merge(
            published: publishedAnswer,
            curated: curatedAnswer.trails,
            limit: limit
        )
        if let failure { throw failure }
        // No re-sort: the two halves are ordered by different things. The
        // published half is newest first and the curated half best match
        // first, and each stays in its own order behind the other — which is
        // also the order the limit was spent in.
        //
        // No outage to report from the curated half, and none to report
        // *about*: it is the rows the last area search already brought back
        // and the pre-built squares around `area`, so it asks Overpass nothing
        // and cannot be rate-limited. A square it could not read is the one
        // thing it says, as a part, so the same text can be asked again. See
        // ``CuratedTrailSourcing/trails(matching:near:limit:)``.
        return CommunityNearbyAnswer(
            listings: rows,
            curated: curatedAnswer.gap.map(CuratedTrailOutcome.partial) ?? .trails(curatedAnswer.trails.count)
        )
    }
}
